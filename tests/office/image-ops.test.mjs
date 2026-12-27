// tests/office/image-ops.test.mjs
//
// Bildoperationen als reine Funktionen auf Pixeldaten: Umkehrbarkeit, Sollwerte
// an kleinen Handbeispielen, neutrale Werte, Alpha-Mischung. Dazu echte Bilder
// aus tests/office/fixtures/bilder/.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { decodePng } from '../../src/core/lib/image/png.js'
import { imagesEqual, createImage, hasAlpha } from '../../src/core/lib/image/pixels.js'
import {
    crop, rotate90, flip, resize, rotateAngle, straightenSize, brightnessContrast, colorAdjust,
    grayscale, sepia, invert, boxBlur, blur, sharpen, composite,
} from '../../src/core/lib/image/ops.js'

const BILDER = join(dirname(fileURLToPath(import.meta.url)), 'fixtures', 'bilder')
const png = path => decodePng(new Uint8Array(readFileSync(join(BILDER, path)))).image

/** Echte Bilder: RGBA mit halbtransparenten Kanten, RGB, Palette, Graustufen 16 Bit, Interlace */
const REAL = {
    'rgba-1': png('poi/VariousPictures-rgba-1.png'),
    'rgba-3': png('poi/VariousPictures-rgba-3.png'),
    rgb: png('poi/pptx2svg-rgb.png'),
    palette: png('poi/VariousPictures-palette.png'),
    'gray16': png('pngsuite/basn0g16.png'),
    interlace: png('pngsuite/basi6a16.png'),
}

/** Kleines Bild aus Pixelliste [r,g,b,a] zeilenweise */
function px(width, height, list) {
    const img = createImage(width, height)
    list.forEach((p, i) => img.data.set(p, i * 4))
    return img
}
const at = (img, x, y) => Array.from(img.data.subarray((y * img.width + x) * 4, (y * img.width + x) * 4 + 4))

/** Glattes Testbild mit Farbverlauf, Kanten und Transparenz */
function synthetic(w, h) {
    const img = createImage(w, h)
    for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
            const i = (y * w + x) * 4
            img.data[i] = (x * 255) / w
            img.data[i + 1] = (y * 255) / h
            img.data[i + 2] = 128 + 100 * Math.sin((x + y) / 20)
            img.data[i + 3] = x > w * 0.8 ? 100 : 255
        }
    }
    return img
}

for (const [name, img] of Object.entries(REAL)) {
    test(`Drehen: 4 × 90° = Original (${name})`, () => {
        let cur = img
        for (let i = 0; i < 4; i++) cur = rotate90(cur, 1)
        assert.ok(imagesEqual(cur, img))
    })
    test(`Drehen: rechts dann links = Original, 180° zweimal (${name})`, () => {
        assert.ok(imagesEqual(rotate90(rotate90(img, 1), -1), img))
        assert.ok(imagesEqual(rotate90(rotate90(img, 2), 2), img))
        assert.ok(imagesEqual(rotate90(rotate90(img, 1), 3), img))
    })
    test(`Spiegeln: zweimal = Original (${name})`, () => {
        assert.ok(imagesEqual(flip(flip(img, 'h'), 'h'), img))
        assert.ok(imagesEqual(flip(flip(img, 'v'), 'v'), img))
        // h und v zusammen = 180° gedreht
        assert.ok(imagesEqual(flip(flip(img, 'h'), 'v'), rotate90(img, 2)))
    })
    test(`Zuschneiden liefert genau den Ausschnitt (${name})`, () => {
        const x = Math.floor(img.width / 5)
        const y = Math.floor(img.height / 7)
        const w = Math.floor(img.width / 2)
        const h = Math.floor(img.height / 3)
        const c = crop(img, x, y, w, h)
        assert.equal(c.width, w)
        assert.equal(c.height, h)
        for (let row = 0; row < h; row++) {
            for (let col = 0; col < w; col++) {
                assert.deepEqual(at(c, col, row), at(img, x + col, y + row))
            }
        }
    })
    test(`Skalieren: Faktor 1 = Original, Zielgröße stimmt (${name})`, () => {
        assert.ok(imagesEqual(resize(img, img.width, img.height), img))
        const small = resize(img, Math.ceil(img.width / 3), Math.ceil(img.height / 2))
        assert.equal(small.width, Math.ceil(img.width / 3))
        assert.equal(small.height, Math.ceil(img.height / 2))
        const big = resize(img, img.width * 2 + 1, img.height + 3)
        assert.equal(big.width, img.width * 2 + 1)
        assert.equal(big.height, img.height + 3)
    })
    test(`Neutrale Werte ändern nichts (${name})`, () => {
        assert.ok(imagesEqual(brightnessContrast(img, 0, 0), img))
        assert.ok(imagesEqual(colorAdjust(img, { saturation: 0, temperature: 0, tint: 0, gamma: 1 }), img))
        assert.ok(imagesEqual(colorAdjust(img, {}), img))
        assert.ok(imagesEqual(rotate90(img, 0), img))
        assert.ok(imagesEqual(rotateAngle(img, 0), img))
        assert.ok(imagesEqual(sharpen(img, 0), img))
        assert.ok(imagesEqual(blur(img, 0), img))
    })
    test(`Eingabe bleibt unverändert (${name})`, () => {
        const before = new Uint8ClampedArray(img.data)
        grayscale(img); sepia(img); invert(img); blur(img, 2); sharpen(img, 1); brightnessContrast(img, 30, 20)
        colorAdjust(img, { saturation: 50, temperature: 20, gamma: 1.4 }); flip(img, 'h'); rotate90(img, 1)
        assert.deepEqual(Array.from(img.data), Array.from(before))
    })
    test(`Filter lassen Alpha unberührt (${name})`, () => {
        for (const out of [grayscale(img), sepia(img), invert(img), blur(img, 2), sharpen(img, 1), boxBlur(img, 1),
            brightnessContrast(img, 20, 20), colorAdjust(img, { saturation: 30, temperature: 40, tint: 10, gamma: 1.3 })]) {
            for (let i = 3; i < img.data.length; i += 4) assert.equal(out.data[i], img.data[i])
        }
    })
}

test('Die Echtbilder enthalten wirklich halbtransparente Pixel', () => {
    assert.ok(hasAlpha(REAL['rgba-1']))
    assert.ok([...REAL['rgba-1'].data].some((v, i) => i % 4 === 3 && v > 0 && v < 255))
})

test('Drehen: 90° im Uhrzeigersinn an einem 3×2-Bild', () => {
    const a = [1, 0, 0, 255]
    const b = [2, 0, 0, 255]
    const c = [3, 0, 0, 255]
    const d = [4, 0, 0, 255]
    const e = [5, 0, 0, 255]
    const f = [6, 0, 0, 255]
    // a b c
    // d e f
    const r = rotate90(px(3, 2, [a, b, c, d, e, f]), 1)
    assert.equal(r.width, 2)
    assert.equal(r.height, 3)
    // d a / e b / f c
    assert.deepEqual([0, 1, 2, 3, 4, 5].map(i => r.data[i * 4]), [4, 1, 5, 2, 6, 3])
    const l = rotate90(px(3, 2, [a, b, c, d, e, f]), 3)
    // c f / b e / a d
    assert.deepEqual([0, 1, 2, 3, 4, 5].map(i => l.data[i * 4]), [3, 6, 2, 5, 1, 4])
})

test('Spiegeln: links/rechts und oben/unten an Handbeispiel', () => {
    const img = px(2, 2, [[1, 0, 0, 255], [2, 0, 0, 255], [3, 0, 0, 255], [4, 0, 0, 255]])
    assert.deepEqual([0, 1, 2, 3].map(i => flip(img, 'h').data[i * 4]), [2, 1, 4, 3])
    assert.deepEqual([0, 1, 2, 3].map(i => flip(img, 'v').data[i * 4]), [3, 4, 1, 2])
})

test('Zuschneiden: Rand wird begrenzt, voller Ausschnitt ist das Original', () => {
    const img = REAL.rgb
    assert.ok(imagesEqual(crop(img, 0, 0, img.width, img.height), img))
    const c = crop(img, img.width - 10, img.height - 10, 99, 99)
    assert.equal(c.width, 10)
    assert.equal(c.height, 10)
})

test('Invertieren, Graustufen, Sepia: Sollwerte', () => {
    assert.deepEqual(at(invert(px(1, 1, [[10, 20, 30, 77]])), 0, 0), [245, 235, 225, 77])
    // 0,299 / 0,587 / 0,114
    assert.deepEqual(at(grayscale(px(1, 1, [[255, 0, 0, 5]])), 0, 0), [76, 76, 76, 5])
    assert.deepEqual(at(grayscale(px(1, 1, [[0, 255, 0, 255]])), 0, 0), [150, 150, 150, 255])
    assert.deepEqual(at(grayscale(px(1, 1, [[0, 0, 255, 255]])), 0, 0), [29, 29, 29, 255])
    assert.deepEqual(at(grayscale(px(1, 1, [[255, 255, 255, 255]])), 0, 0), [255, 255, 255, 255])
    assert.deepEqual(at(sepia(px(1, 1, [[100, 100, 100, 9]])), 0, 0), [135, 120, 94, 9])
    // Weiß läuft über: Rot und Grün klemmen bei 255
    assert.deepEqual(at(sepia(px(1, 1, [[255, 255, 255, 255]])), 0, 0), [255, 255, 239, 255])
})

test('Helligkeit, Kontrast, Gamma, Sättigung, Temperatur: Sollwerte', () => {
    // Helligkeit +20 % = +51 Stufen
    assert.deepEqual(at(brightnessContrast(px(1, 1, [[100, 0, 250, 40]]), 20, 0), 0, 0), [151, 51, 255, 40])
    // Kontrast 50: Faktor 2,954 um den Mittelwert 128
    assert.deepEqual(at(brightnessContrast(px(1, 1, [[138, 128, 118, 255]]), 0, 50), 0, 0), [158, 128, 98, 255])
    // Gamma 2: 255·(64/255)^0,5
    assert.deepEqual(at(colorAdjust(px(1, 1, [[64, 0, 255, 255]]), { gamma: 2 }), 0, 0), [128, 0, 255, 255])
    // Sättigung −100: Grau (Luma 124,2); +100: doppelter Abstand zum Grau
    assert.deepEqual(at(colorAdjust(px(1, 1, [[200, 100, 50, 255]]), { saturation: -100 }), 0, 0), [124, 124, 124, 255])
    assert.deepEqual(at(colorAdjust(px(1, 1, [[200, 100, 50, 255]]), { saturation: 100 }), 0, 0), [255, 76, 0, 255])
    // Wärme +50: Rot ×1,15, Blau ×0,85, Grün unverändert
    assert.deepEqual(at(colorAdjust(px(1, 1, [[100, 100, 100, 255]]), { temperature: 50 }), 0, 0), [115, 100, 85, 255])
    // Tönung +50 (Magenta): Grün ×0,85
    assert.deepEqual(at(colorAdjust(px(1, 1, [[100, 100, 100, 255]]), { tint: 50 }), 0, 0), [100, 85, 100, 255])
})

test('Weichzeichnen eines Einzelpunkts (Mittelwert-Fenster 3×3)', () => {
    const img = createImage(5, 5)
    for (let i = 0; i < 25; i++) img.data.set([0, 0, 0, 255], i * 4)
    img.data.set([90, 180, 45, 255], (2 * 5 + 2) * 4)
    const out = boxBlur(img, 1)
    for (let y = 0; y < 5; y++) {
        for (let x = 0; x < 5; x++) {
            const inner = Math.abs(x - 2) <= 1 && Math.abs(y - 2) <= 1
            assert.deepEqual(at(out, x, y), inner ? [10, 20, 5, 255] : [0, 0, 0, 255], `(${x},${y})`)
        }
    }
})

test('Weichzeichnen: Fläche bleibt gleich, transparente Pixel färben nicht ab', () => {
    const flat = createImage(7, 7)
    for (let i = 0; i < 49; i++) flat.data.set([30, 60, 90, 255], i * 4)
    assert.deepEqual(Array.from(blur(flat, 2).data), Array.from(flat.data))
    // links deckend rot, rechts völlig transparent mit grellgrüner Farbe: Rot darf nicht grün werden
    const img = createImage(6, 1)
    for (let x = 0; x < 6; x++) img.data.set(x < 3 ? [200, 0, 0, 255] : [0, 255, 0, 0], x * 4)
    const out = boxBlur(img, 1)
    for (let x = 0; x < 3; x++) assert.deepEqual(at(out, x, 0), [200, 0, 0, 255])
})

test('Schärfen: Fläche bleibt, Kante bekommt Überschwinger', () => {
    const img = createImage(12, 1)
    for (let x = 0; x < 12; x++) img.data.set(x < 6 ? [100, 100, 100, 255] : [150, 150, 150, 255], x * 4)
    const out = sharpen(img, 1, 1)
    assert.equal(out.data[0], 100)
    assert.equal(out.data[11 * 4], 150)
    assert.ok(out.data[5 * 4] < 100)
    assert.ok(out.data[6 * 4] > 150)
})

test('composite gegen von Hand gerechnete Alpha-Mischung', () => {
    // 50 % Rot (Alpha 128) über deckendem Grau
    const base = px(2, 1, [[100, 100, 100, 255], [100, 100, 100, 255]])
    const layer = px(1, 1, [[200, 0, 0, 128]])
    const out = composite(base, layer, 0, 0)
    assert.deepEqual(at(out, 0, 0), [150, 50, 50, 255])
    assert.deepEqual(at(out, 1, 0), [100, 100, 100, 255], 'außerhalb der Ebene unberührt')
    // Halbtransparent über halbtransparent: oa = 0,752; r = 128/0,752; b = 63,75/0,752
    const half = px(1, 1, [[0, 0, 255, 128]])
    const mix = composite(half, px(1, 1, [[255, 0, 0, 128]]), 0, 0)
    assert.deepEqual(at(mix, 0, 0), [170, 0, 85, 192])
    // Deckend ersetzt, Alpha 0 ändert nichts, Überstand wird abgeschnitten
    assert.deepEqual(at(composite(base, px(1, 1, [[1, 2, 3, 255]]), 1, 0), 1, 0), [1, 2, 3, 255])
    assert.deepEqual(at(composite(base, px(1, 1, [[1, 2, 3, 0]]), 0, 0), 0, 0), [100, 100, 100, 255])
    const clipped = composite(base, px(3, 3, new Array(9).fill([9, 9, 9, 255])), 1, -2)
    assert.deepEqual(at(clipped, 0, 0), [100, 100, 100, 255])
    assert.deepEqual(at(clipped, 1, 0), [9, 9, 9, 255])
})

test('Skalieren: Flächenmittelung beim Verkleinern, Farbmittel bleibt', () => {
    // 2×2 → 1×1: Mittel der vier Pixel
    const out = resize(px(2, 2, [[0, 0, 0, 255], [100, 0, 0, 255], [200, 0, 0, 255], [100, 40, 0, 255]]), 1, 1)
    assert.deepEqual(at(out, 0, 0), [100, 10, 0, 255])
    // 3 → 2 Pixel: Fenster 1,5 breit, Mitte zählt halb in beide
    const row = resize(px(3, 1, [[0, 0, 0, 255], [90, 0, 0, 255], [180, 0, 0, 255]]), 2, 1)
    assert.deepEqual([row.data[0], row.data[4]], [30, 150])
    // Echtbild: Mittelwert des Bilds bleibt (Flächenmittelung)
    const img = REAL.rgb
    const small = resize(img, 32, 32)
    const mean = im => { let s = 0; for (let i = 0; i < im.data.length; i += 4) s += im.data[i]; return s / (im.data.length / 4) }
    assert.ok(Math.abs(mean(img) - mean(small)) < 1)
})

test('Skalieren: Vergrößern bikubisch bleibt auf Flächen exakt, Transparenz färbt nicht ab', () => {
    const flat = createImage(4, 4)
    for (let i = 0; i < 16; i++) flat.data.set([10, 200, 90, 255], i * 4)
    const big = resize(flat, 9, 7)
    for (let i = 0; i < big.data.length; i += 4) assert.deepEqual(Array.from(big.data.subarray(i, i + 4)), [10, 200, 90, 255])
    // links rot deckend, rechts transparent-grün: nirgends grünliche Pixel mit Alpha
    const t = px(2, 1, [[255, 0, 0, 255], [0, 255, 0, 0]])
    const up = resize(t, 8, 1)
    for (let x = 0; x < 8; x++) {
        const p = at(up, x, 0)
        if (p[3] > 0) assert.ok(p[1] <= 1, `Grün schimmert durch bei x=${x}: ${p}`)
    }
})

test('Begradigen: Größe, keine leeren Ecken, 0° = Original, Rundlauf', () => {
    const img = synthetic(120, 80)
    for (let i = 3; i < img.data.length; i += 4) img.data[i] = 255
    assert.ok(rotateAngle(img, 0) === img)
    const s = straightenSize(120, 80, 10)
    const out = rotateAngle(img, 10)
    assert.equal(out.width, s.width)
    assert.equal(out.height, s.height)
    assert.ok(s.width < 120 && s.height < 80)
    assert.equal(s.width / s.height, 1.5, 'Seitenverhältnis bleibt (±Rundung)')
    assert.ok(!hasAlpha(out), 'der Ausschnitt liegt ganz im gedrehten Bild')
    // Einfarbig bleibt einfarbig
    const flat = createImage(60, 40)
    for (let i = 0; i < flat.data.length; i += 4) flat.data.set([40, 80, 120, 255], i)
    const fo = rotateAngle(flat, -7.5)
    for (let i = 0; i < fo.data.length; i += 4) assert.deepEqual(Array.from(fo.data.subarray(i, i + 4)), [40, 80, 120, 255])
    // Eine senkrechte Linie wird um +θ im Uhrzeigersinn geneigt: oben liegt sie weiter rechts als unten
    const line = createImage(101, 101)
    for (let y = 0; y < 101; y++) for (let x = 0; x < 101; x++) line.data.set(x === 50 ? [0, 0, 0, 255] : [255, 255, 255, 255], (y * 101 + x) * 4)
    const tilted = rotateAngle(line, 10)
    const col = row => { let best = 0; for (let x = 0; x < tilted.width; x++) if (tilted.data[(row * tilted.width + x) * 4] < tilted.data[(row * tilted.width + best) * 4]) best = x; return best }
    assert.ok(col(0) > col(tilted.height - 1), 'Uhrzeigersinn: obere Hälfte wandert nach rechts')
})
