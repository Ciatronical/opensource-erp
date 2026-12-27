// tests/office/image-history.test.mjs
//
// Verlauf (Rückgängig/Wiederherstellen, ungespeichert-Zustand) und die Gleichheit
// von Vorschau und Endergebnis.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createHistory } from '../../src/core/lib/image/history.js'
import { openImageSession } from '../../src/core/lib/image/session.js'
import { applyOps, applyOp, outputSize } from '../../src/core/lib/image/ops.js'
import { decodePng } from '../../src/core/lib/image/png.js'
import { resize } from '../../src/core/lib/image/resample.js'
import { imagesEqual, meanAbsDiff, createImage } from '../../src/core/lib/image/pixels.js'

const BILDER = join(dirname(fileURLToPath(import.meta.url)), 'fixtures', 'bilder')
const load = path => new Uint8Array(readFileSync(join(BILDER, path)))

test('Verlauf: Rückgängig und Wiederherstellen ergeben exakt die früheren Zustände', () => {
    const h = createHistory()
    const states = [h.ops().map(o => o.type)]
    for (const t of ['crop', 'rotate', 'filter', 'light']) {
        h.push({ type: t })
        states.push(h.ops().map(o => o.type))
    }
    for (let i = 3; i >= 0; i--) {
        assert.equal(h.undo(), true)
        assert.deepEqual(h.ops().map(o => o.type), states[i])
    }
    assert.equal(h.undo(), false)
    assert.equal(h.canUndo(), false)
    for (let i = 1; i <= 4; i++) {
        assert.equal(h.redo(), true)
        assert.deepEqual(h.ops().map(o => o.type), states[i])
    }
    assert.equal(h.redo(), false)
})

test('Verlauf: neue Operation nach Rückgängig verwirft den Wiederherstellen-Zweig', () => {
    const h = createHistory()
    h.push({ type: 'a' }); h.push({ type: 'b' }); h.push({ type: 'c' })
    h.undo(); h.undo()
    assert.equal(h.canRedo(), true)
    h.push({ type: 'x' })
    assert.equal(h.canRedo(), false)
    assert.equal(h.total(), 2)
    assert.deepEqual(h.ops().map(o => o.type), ['a', 'x'])
    assert.equal(h.redo(), false)
})

test('Verlauf: ungespeichert-Zustand folgt dem Stand, nicht der Anzahl', () => {
    const h = createHistory()
    assert.equal(h.isDirty(), false)
    h.push({ type: 'a' })
    assert.equal(h.isDirty(), true)
    h.undo()
    assert.equal(h.isDirty(), false, 'alles zurückgenommen = unverändert')
    h.redo()
    assert.equal(h.isDirty(), true)
    h.markSaved()
    assert.equal(h.isDirty(), false)
    h.push({ type: 'b' })
    assert.equal(h.isDirty(), true)
    h.undo()
    assert.equal(h.isDirty(), false, 'zurück auf den gespeicherten Stand')
    h.undo()
    assert.equal(h.isDirty(), true, 'hinter den gespeicherten Stand zurück ist wieder ungespeichert')
    // Zweig ersetzen: gleiche Länge, anderer Inhalt
    h.redo()
    h.undo()
    h.push({ type: 'c' })
    assert.equal(h.isDirty(), true)
})

test('Sitzung: Rückgängig/Wiederherstellen liefert pixelgleiche Vorschauen und Endbilder', async () => {
    const bytes = load('poi/VariousPictures-rgba-3.png')
    const s = await openImageSession(bytes, { ext: 'png' })
    const steps = [
        { type: 'crop', x: 10, y: 8, width: 200, height: 150 },
        { type: 'rotate', quarter: 1 },
        { type: 'light', brightness: 15, contrast: 10 },
        { type: 'filter', name: 'sepia' },
    ]
    const previews = [s.preview()]
    const sizes = [s.size()]
    for (const op of steps) {
        s.push(op)
        previews.push(s.preview())
        sizes.push(s.size())
    }
    const full = await s.getBytes()
    for (let i = steps.length - 1; i >= 0; i--) {
        s.undo()
        assert.ok(imagesEqual(s.preview(), previews[i]), `Zustand ${i}`)
        assert.deepEqual(s.size(), sizes[i])
    }
    assert.equal(s.isDirty(), false)
    for (let i = 0; i < steps.length; i++) {
        s.redo()
        assert.ok(imagesEqual(s.preview(), previews[i + 1]), `wiederhergestellt ${i + 1}`)
    }
    assert.ok(imagesEqual(decodePng((await s.getBytes()).bytes).image, decodePng(full.bytes).image))
    // Neue Operation nach Rückgängig: Zweig weg
    s.undo(); s.undo()
    s.push({ type: 'flip', axis: 'h' })
    assert.equal(s.canRedo(), false)
})

test('Sitzung: markSaved macht den Stand zum neuen „unverändert“', async () => {
    const bytes = load('pngsuite/basn6a08.png')
    const s = await openImageSession(bytes, { ext: 'png' })
    s.push({ type: 'flip', axis: 'v' })
    const saved = await s.getBytes()
    assert.equal(s.isDirty(), true)
    s.markSaved()
    assert.equal(s.isDirty(), false)
    const again = await s.getBytes()
    assert.equal(Buffer.compare(Buffer.from(again.bytes), Buffer.from(saved.bytes)), 0, 'gespeicherte Bytes unverändert zurück')
    s.undo()
    assert.equal(s.isDirty(), true, 'hinter den gespeicherten Stand')
})

/** Glattes Bild mit Kanten, Verläufen und Transparenz */
function photoLike(w, h) {
    const img = createImage(w, h)
    for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
            const i = (y * w + x) * 4
            const dx = x - w / 2
            const dy = y - h / 2
            const inside = dx * dx + dy * dy < (h / 3) ** 2
            img.data[i] = inside ? 230 : (x * 200) / w
            img.data[i + 1] = inside ? 60 : (y * 200) / h
            img.data[i + 2] = 100 + 80 * Math.sin(x / 25) * Math.cos(y / 31)
            img.data[i + 3] = x < 20 ? 140 : 255
        }
    }
    return img
}

test('Vorschau = Endergebnis: dieselbe Operationsliste verkleinert und voll gibt (fast) dasselbe Bild', () => {
    const base = photoLike(480, 320)
    const textLayer = createImage(60, 24)
    for (let i = 0; i < 60 * 24; i++) textLayer.data.set([255, 255, 255, i % 60 < 30 ? 255 : 90], i * 4)
    const ops = [
        { type: 'crop', x: 24, y: 16, width: 400, height: 280 },
        { type: 'rotate', quarter: 1 },
        { type: 'light', brightness: 10, contrast: 20 },
        { type: 'color', saturation: 30, temperature: 15, tint: -10, gamma: 1.2 },
        { type: 'filter', name: 'blur', amount: 3 },
        { type: 'composite', x: 40, y: 60, layer: textLayer },
        { type: 'flip', axis: 'h' },
        { type: 'resize', width: 200, height: 280 },
        { type: 'filter', name: 'sharpen', amount: 1 },
        { type: 'filter', name: 'grayscale' },
    ]
    for (const scale of [0.5, 0.25]) {
        const small = resize(base, base.width * scale, base.height * scale)
        const preview = applyOps(small, ops, scale)
        const full = applyOps(base, ops, 1)
        const ref = resize(full, preview.width, preview.height)
        assert.ok(Math.abs(preview.width - full.width * scale) <= 1 && Math.abs(preview.height - full.height * scale) <= 1, `Größe bei ${scale}: ${preview.width}×${preview.height} vs ${full.width}×${full.height}`)
        const diff = meanAbsDiff(preview, ref, true)
        assert.ok(diff < 3, `mittlere Abweichung bei Maßstab ${scale}: ${diff.toFixed(2)}`)
    }
})

test('Vorschau = Endergebnis: einzelne Operationen auf Echtbild (224×136, Maßstab genau 1/2)', () => {
    const img = decodePng(load('poi/VariousPictures-rgba-2.png')).image
    assert.deepEqual([img.width, img.height], [224, 136])
    const s = 0.5
    const small = resize(img, img.width * s, img.height * s)
    const cases = [
        { type: 'crop', x: 20, y: 10, width: 180, height: 120 },
        { type: 'rotate', quarter: 3 },
        { type: 'flip', axis: 'v' },
        { type: 'straighten', angle: 4 },
        { type: 'resize', width: 100, height: 70 },
        { type: 'resize', width: 400, height: 300 },
        { type: 'light', brightness: -20, contrast: 30 },
        { type: 'color', saturation: -40, temperature: -30, tint: 20, gamma: 0.8 },
        { type: 'filter', name: 'sepia' },
        { type: 'filter', name: 'invert' },
        { type: 'filter', name: 'blur', amount: 4 },
        { type: 'filter', name: 'sharpen', amount: 1 },
    ]
    for (const op of cases) {
        const preview = applyOp(small, op, s)
        const full = applyOp(img, op, 1)
        const ref = resize(full, preview.width, preview.height)
        const diff = meanAbsDiff(preview, ref, true)
        assert.ok(diff < 4, `${op.type}${op.name ? ':' + op.name : ''}: ${diff.toFixed(2)}`)
    }
})

test('Sitzung: große Bilder bekommen eine verkleinerte Vorschau, Speichern rechnet voll', async () => {
    // 600×400 mit Vorschau auf höchstens 150 Pixel
    const big = photoLike(600, 400)
    const { encodePng } = await import('../../src/core/lib/image/png.js')
    const bytes = encodePng(big, null).bytes
    const s = await openImageSession(bytes, { ext: 'png', previewMax: 150 })
    assert.equal(s.scale, 0.25)
    assert.deepEqual(s.original, { width: 600, height: 400 })
    assert.deepEqual([s.preview().width, s.preview().height], [150, 100])
    s.push({ type: 'crop', x: 100, y: 80, width: 300, height: 200 })
    s.push({ type: 'rotate', quarter: 1 })
    assert.deepEqual(s.size(), { width: 200, height: 300 })
    assert.deepEqual([s.preview().width, s.preview().height], [50, 75])
    const out = decodePng((await s.getBytes()).bytes).image
    assert.deepEqual([out.width, out.height], [200, 300])
    // Vorschau einer noch nicht übernommenen Operation
    const p = s.previewWith({ type: 'resize', width: 100, height: 150 })
    assert.deepEqual([p.width, p.height], [25, 38])
    assert.deepEqual(outputSize({ type: 'resize', width: 100, height: 150 }, 200, 300), { width: 100, height: 150 })
    // Der volle Stand wurde zwischengespeichert: zweiter Aufruf liefert dieselben Bytes
    const a = (await s.getBytes()).bytes
    const b = (await s.getBytes()).bytes
    assert.equal(Buffer.compare(Buffer.from(a), Buffer.from(b)), 0)
})

test('Sitzung: Zwischenspeicher der Vorschau — Regleränderung rechnet nur die letzte Operation neu', async () => {
    const s = await openImageSession(load('poi/VariousPictures-rgba-1.png'), { ext: 'png' })
    s.push({ type: 'filter', name: 'blur', amount: 2 })
    s.push({ type: 'rotate', quarter: 1 })
    const first = s.preview()
    assert.ok(s.preview() === first, 'derselbe Zwischenstand kommt aus dem Speicher')
    const undone = (s.undo(), s.preview())
    s.redo()
    assert.ok(s.preview() === first)
    assert.ok(undone !== first)
})
