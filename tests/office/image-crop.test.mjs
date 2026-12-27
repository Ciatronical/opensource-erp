// tests/office/image-crop.test.mjs
//
// Auswahlrahmen beim Zuschneiden: Seitenverhältnis, Verschieben, Ziehen an den Griffen.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { fitRatio, moveRect, resizeRect } from '../../src/core/lib/image/crop-rect.js'

const near = (a, b) => Math.abs(a - b) < 1e-9
const inside = (r, W, H) => r.x >= -1e-9 && r.y >= -1e-9 && r.x + r.w <= W + 1e-9 && r.y + r.h <= H + 1e-9

test('Seitenverhältnis: größtes mittiges Rechteck', () => {
    assert.deepEqual(fitRatio(400, 300, 1), { x: 50, y: 0, w: 300, h: 300 })
    assert.deepEqual(fitRatio(400, 300, 16 / 9), { x: 0, y: (300 - 225) / 2, w: 400, h: 225 })
    const r = fitRatio(300, 400, 4 / 3)
    assert.ok(near(r.w, 300) && near(r.h, 225))
})

test('Verschieben bleibt im Bild', () => {
    const r = { x: 10, y: 10, w: 100, h: 50 }
    assert.deepEqual(moveRect(r, -50, -50, 400, 300), { x: 0, y: 0, w: 100, h: 50 })
    assert.deepEqual(moveRect(r, 1000, 1000, 400, 300), { x: 300, y: 250, w: 100, h: 50 })
    assert.deepEqual(moveRect(r, 5, 7, 400, 300), { x: 15, y: 17, w: 100, h: 50 })
})

test('Frei ziehen: Kanten folgen dem Zeiger, begrenzt durch Bild und Mindestgröße', () => {
    const r = { x: 100, y: 100, w: 100, h: 100 }
    assert.deepEqual(resizeRect(r, 'e', 30, 99, 400, 300), { x: 100, y: 100, w: 130, h: 100 })
    assert.deepEqual(resizeRect(r, 'nw', -20, -10, 400, 300), { x: 80, y: 90, w: 120, h: 110 })
    assert.deepEqual(resizeRect(r, 'se', 1000, 1000, 400, 300), { x: 100, y: 100, w: 300, h: 200 })
    assert.deepEqual(resizeRect(r, 'w', 500, 0, 400, 300, null, 8), { x: 192, y: 100, w: 8, h: 100 })
    assert.deepEqual(resizeRect(r, 'n', -500, -500, 400, 300), { x: 100, y: 0, w: 100, h: 200 })
})

test('Mit festem Seitenverhältnis bleibt es erhalten und der Rahmen im Bild', () => {
    const W = 400
    const H = 300
    const base = { x: 100, y: 75, w: 160, h: 120 }
    for (const ratio of [1, 4 / 3, 16 / 9, 3 / 4]) {
        const start = fitRatio(200, 200, ratio)
        const r0 = { x: 100 + start.x, y: 50 + start.y, w: start.w, h: start.h }
        for (const handle of ['n', 's', 'e', 'w', 'ne', 'nw', 'se', 'sw']) {
            for (const [dx, dy] of [[20, 10], [-30, -40], [500, 500], [-500, -500], [0, 0]]) {
                const r = resizeRect(r0, handle, dx, dy, W, H, ratio)
                assert.ok(near(r.w / r.h, ratio), `${handle} ${dx},${dy}: ${r.w}/${r.h}`)
                assert.ok(inside(r, W, H), `${handle} ${dx},${dy}: ${JSON.stringify(r)}`)
                assert.ok(Math.min(r.w, r.h) >= 1 - 1e-9)
            }
        }
    }
    // Ecke: gegenüberliegende Ecke bleibt stehen
    const r = resizeRect(base, 'se', 40, 0, W, H, 4 / 3)
    assert.ok(near(r.x, 100) && near(r.y, 75))
    assert.ok(near(r.w, 200) && near(r.h, 150))
    const nw = resizeRect(base, 'nw', -40, 0, W, H, 4 / 3)
    assert.ok(near(nw.x + nw.w, 260) && near(nw.y + nw.h, 195))
})
