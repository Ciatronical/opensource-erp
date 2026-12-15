// tests/office/image-png.test.mjs
//
// PNG verlustfrei: lesen → schreiben → lesen ist pixelgleich, ohne Änderung
// kommen die Originalbytes zurück, Profil-/Gamma-/Textchunks bleiben erhalten.
// Testdateien: die PngSuite von Willem van Schaik und PNGs aus Office-Dokumenten.
// JPEG/WebP lassen sich unter Node ohne Canvas nicht kodieren — dafür gibt es
// weiter unten nur Tests der Logik mit einer Attrappe (siehe Kommentar dort).

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { crc32 } from 'node:zlib'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { zlibSync } from 'fflate'
import { decodePng, encodePng, listChunks } from '../../src/core/lib/image/png.js'
import { openImageSession } from '../../src/core/lib/image/session.js'
import { detectFormat, inspectJpeg, inspectWebp, gifFrameCount } from '../../src/core/lib/image/format.js'
import { imagesEqual, createImage } from '../../src/core/lib/image/pixels.js'
import { crop } from '../../src/core/lib/image/ops.js'

const BILDER = join(dirname(fileURLToPath(import.meta.url)), 'fixtures', 'bilder')
const load = path => new Uint8Array(readFileSync(join(BILDER, path)))
const same = (a, b) => a.length === b.length && Buffer.compare(Buffer.from(a), Buffer.from(b)) === 0

const suite = readdirSync(join(BILDER, 'pngsuite')).filter(f => f.endsWith('.png')).map(f => `pngsuite/${f}`)
const poi = readdirSync(join(BILDER, 'poi')).filter(f => f.endsWith('.png')).map(f => `poi/${f}`)
const ALL = [...suite, ...poi]

test('Es sind genug echte PNGs da', () => {
    assert.ok(suite.length >= 150, String(suite.length))
    assert.ok(poi.length >= 5)
})

for (const file of ALL) {
    test(`PNG lesen → schreiben → lesen pixelgleich: ${file}`, () => {
        const bytes = load(file)
        const a = decodePng(bytes)
        assert.equal(a.image.data.length, a.image.width * a.image.height * 4)
        const out = encodePng(a.image, a.meta)
        const b = decodePng(out.bytes)
        assert.equal(b.image.width, a.image.width)
        assert.equal(b.image.height, a.image.height)
        assert.ok(same(b.image.data, a.image.data), 'Pixel weichen ab')
        // Interlace bleibt, wie es war
        assert.equal(b.meta.interlaced, a.meta.interlaced)
    })

    test(`Ohne Änderung gespeichert = Originalbytes: ${file}`, async () => {
        const bytes = load(file)
        const s = await openImageSession(bytes, { ext: 'png' })
        assert.equal(s.isDirty(), false)
        const r = await s.getBytes()
        assert.ok(same(r.bytes, bytes))
        assert.equal(r.ext, undefined)
        // Änderung und alles zurück: wieder die Originalbytes
        s.push({ type: 'rotate', quarter: 1 })
        assert.equal(s.isDirty(), true)
        s.undo()
        assert.equal(s.isDirty(), false)
        assert.ok(same((await s.getBytes()).bytes, bytes))
    })
}

test('Interlace-PNG liest dieselben Pixel wie das nicht verschachtelte Gegenstück (PngSuite)', () => {
    const pairs = []
    for (const f of suite) {
        const m = f.match(/pngsuite\/(basi)(.*)\.png$/)
        if (m) pairs.push([f, `pngsuite/basn${m[2]}.png`])
        const s = f.match(/pngsuite\/(s\d\d)i(3p0\d)\.png$/)
        if (s) pairs.push([f, `pngsuite/${s[1]}n${s[2]}.png`])
    }
    assert.ok(pairs.length >= 20, String(pairs.length))
    for (const [i, n] of pairs) {
        const a = decodePng(load(i))
        const b = decodePng(load(n))
        assert.equal(a.meta.interlaced, true, i)
        assert.equal(b.meta.interlaced, false, n)
        assert.ok(same(a.image.data, b.image.data), `${i} ≠ ${n}`)
    }
})

test('Gegenprobe mit ffmpeg: gleiche Pixel wie ein unabhängiger Dekoder (falls ffmpeg da ist)', t => {
    try {
        execFileSync('ffmpeg', ['-version'], { stdio: 'ignore' })
    } catch {
        return t.skip('ffmpeg nicht installiert')
    }
    let checked = 0
    for (const f of suite) {
        // tbbn0g04: ffmpeg wendet den Transparenzschlüssel bei 4-Bit-Grau nicht an (Spezifikation: 15 = weiß = durchsichtig)
        if (f.includes('tbbn0g04')) continue
        let ref
        try {
            ref = execFileSync('ffmpeg', ['-v', 'error', '-i', join(BILDER, f), '-f', 'rawvideo', '-pix_fmt', 'rgba', '-'], { maxBuffer: 1e8, stdio: ['ignore', 'pipe', 'ignore'] })
        } catch {
            continue // ffmpeg kann sehr kleine Dateien nicht öffnen
        }
        const mine = decodePng(load(f)).image.data
        assert.equal(ref.length, mine.length, f)
        // 16 → 8 Bit: ffmpeg schneidet ab, wir runden (Abweichung höchstens 1)
        const tol = /16\.png$/.test(f) ? 1 : 0
        for (let i = 0; i < ref.length; i++) assert.ok(Math.abs(ref[i] - mine[i]) <= tol, `${f} @${i}: ${ref[i]} ≠ ${mine[i]}`)
        checked++
    }
    assert.ok(checked > 100, String(checked))
})

test('PngSuite: bekannte Eigenschaften werden richtig gelesen', () => {
    const q = f => decodePng(load(`pngsuite/${f}.png`))
    assert.equal(q('basn0g01').meta.depth, 1)
    assert.equal(q('basn0g16').meta.depth, 16)
    assert.equal(q('basn3p04').meta.colorType, 3)
    assert.equal(q('basi2c08').meta.interlaced, true)
    // tRNS bei Palette: Alpha je Eintrag; bei Grau: Schlüsselfarbe
    const tp = q('tp1n3p08').image.data
    assert.ok([...tp].some((v, i) => i % 4 === 3 && v < 255))
    const tb = q('tbwn0g16').image.data
    assert.ok([...tb].some((v, i) => i % 4 === 3 && v === 0))
    // Graustufen mit Alpha 16 Bit bleibt als halbtransparent erhalten
    assert.ok([...q('basn4a16').image.data].some((v, i) => i % 4 === 3 && v > 0 && v < 255))
})

test('Warnungen: 16 Bit, Palette, niedrige Tiefe, verworfene Chunks — erst bei Änderung', async () => {
    const warn = async (file, edit = true) => {
        const s = await openImageSession(load(file), { ext: 'png' })
        const before = s.warnings().map(w => w.code)
        if (edit) s.push({ type: 'flip', axis: 'h' })
        return { before, after: s.warnings() }
    }
    let r = await warn('pngsuite/basn2c16.png')
    assert.deepEqual(r.before, [])
    assert.ok(r.after.some(w => w.code === 'png_16bit_reduced'))
    r = await warn('pngsuite/basn3p04.png')
    assert.deepEqual(r.before, [])
    assert.ok(r.after.some(w => w.code === 'png_palette_expanded'))
    r = await warn('pngsuite/basn0g02.png')
    assert.ok(r.after.some(w => w.code === 'png_depth_changed' && w.detail === '2'))
    r = await warn('pngsuite/cs3n2c16.png') // sBIT wird nicht übernommen
    const dropped = r.after.find(w => w.code === 'png_chunks_dropped')
    assert.ok(dropped && dropped.count >= 1 && /sBIT/.test(dropped.detail), JSON.stringify(r.after))
    r = await warn('pngsuite/basn6a08.png') // 8 Bit RGBA: nichts zu melden
    assert.deepEqual(r.after, [])
})

test('Gamma, Primärvalenzen, Auflösung, Text und EXIF bleiben als Originalbytes erhalten', async () => {
    const files = ['g25n2c08', 'ccwn2c08', 'cdfn2c08', 'ct1n0g04', 'ctzn0g04', 'ctjn0g04', 'exif2c08', 'cs8n2c08', 'cm0n0g04']
    for (const f of files) {
        const bytes = load(`pngsuite/${f}.png`)
        const keepTypes = new Set(['iCCP', 'sRGB', 'gAMA', 'cHRM', 'pHYs', 'tEXt', 'zTXt', 'iTXt', 'eXIf'])
        const src = listChunks(bytes).filter(c => keepTypes.has(c.type))
        assert.ok(src.length >= 1, f)
        const s = await openImageSession(bytes, { ext: 'png' })
        s.push({ type: 'rotate', quarter: 1 })
        const out = (await s.getBytes()).bytes
        const dst = listChunks(out).filter(c => keepTypes.has(c.type))
        assert.deepEqual(dst.map(c => c.type), src.map(c => c.type), f)
        for (let i = 0; i < src.length; i++) assert.ok(same(out.subarray(dst[i].start, dst[i].end), bytes.subarray(src[i].start, src[i].end)), `${f} ${src[i].type}`)
        // und die Datei bleibt lesbar mit den gedrehten Pixeln
        assert.equal(decodePng(out).image.width, decodePng(bytes).image.height)
    }
})

/** PNG mit eingefügtem Chunk hinter IHDR (CRC mit node:zlib) */
function withChunk(bytes, type, body) {
    const head = Buffer.alloc(8)
    head.writeUInt32BE(body.length, 0)
    head.write(type, 4, 'latin1')
    const crc = Buffer.alloc(4)
    crc.writeUInt32BE(crc32(Buffer.concat([head.subarray(4), Buffer.from(body)])), 0)
    const at = 8 + 25
    return new Uint8Array(Buffer.concat([Buffer.from(bytes.subarray(0, at)), head, Buffer.from(body), crc, Buffer.from(bytes.subarray(at))]))
}

function fakeProfile(space) {
    const p = new Uint8Array(132)
    p.set(Buffer.from(space, 'latin1'), 16)
    return p
}

test('Eingebettetes Farbprofil (iCCP) bleibt erhalten; passt es nicht mehr zum Farbmodell, wird es verworfen und gemeldet', async () => {
    const iccp = space => {
        const name = Buffer.from('Testprofil\0\0', 'latin1')
        return Buffer.concat([name, Buffer.from(zlibSync(fakeProfile(space)))])
    }
    // RGB-Profil auf RGB-Bild
    const rgb = withChunk(load('pngsuite/basn2c08.png'), 'iCCP', iccp('RGB '))
    let s = await openImageSession(rgb, { ext: 'png' })
    s.push({ type: 'flip', axis: 'v' })
    let out = (await s.getBytes()).bytes
    assert.ok(listChunks(out).some(c => c.type === 'iCCP'))
    // Graustufenbild, Graustufen-Profil, Ergebnis bleibt grau → bleibt
    const gray = withChunk(load('pngsuite/basn0g08.png'), 'iCCP', iccp('GRAY'))
    s = await openImageSession(gray, { ext: 'png' })
    s.push({ type: 'flip', axis: 'v' })
    out = (await s.getBytes()).bytes
    assert.ok(listChunks(out).some(c => c.type === 'iCCP'))
    assert.equal(decodePng(out).meta.colorType, 0, 'bleibt Graustufen')
    // Sepia macht das Graubild farbig: Graustufen-Profil passt nicht mehr
    s.push({ type: 'filter', name: 'sepia' })
    const r = await s.getBytes()
    assert.ok(!listChunks(r.bytes).some(c => c.type === 'iCCP'))
    assert.ok(r.warnings.some(w => w.code === 'png_profile_dropped'))
    assert.equal(decodePng(r.bytes).meta.colorType, 2)
})

test('Nach Zuschneiden sind die verbliebenen Pixel exakt die des Originals (auch halbtransparente)', async () => {
    for (const f of ['poi/VariousPictures-rgba-1.png', 'poi/VariousPictures-rgba-2.png', 'pngsuite/basn6a16.png', 'pngsuite/basn3p08.png', 'poi/pptx2svg-rgb.png']) {
        const bytes = load(f)
        const orig = decodePng(bytes).image
        const op = { type: 'crop', x: 3, y: 5, width: Math.floor(orig.width / 2), height: Math.floor(orig.height / 2) }
        const s = await openImageSession(bytes, { ext: 'png' })
        s.push(op)
        assert.deepEqual(s.size(), { width: op.width, height: op.height })
        const saved = (await s.getBytes()).bytes
        const back = decodePng(saved).image
        assert.ok(imagesEqual(back, crop(orig, op.x, op.y, op.width, op.height)), f)
    }
    // und die halbtransparenten Pixel sind wirklich dabei
    const img = decodePng(load('poi/VariousPictures-rgba-1.png')).image
    const sub = crop(img, 0, 0, img.width, img.height)
    assert.ok([...sub.data].some((v, i) => i % 4 === 3 && v > 0 && v < 255))
})

test('Gespeichertes PNG bleibt Graustufen/RGB/RGBA je nach Inhalt und wächst nicht unnötig', async () => {
    const check = async (file, colorType) => {
        const s = await openImageSession(load(file), { ext: 'png' })
        s.push({ type: 'flip', axis: 'h' })
        const m = decodePng((await s.getBytes()).bytes).meta
        assert.equal(m.colorType, colorType, file)
    }
    await check('pngsuite/basn0g08.png', 0)
    await check('pngsuite/basn4a08.png', 4)
    await check('pngsuite/basn2c08.png', 2)
    await check('pngsuite/basn6a08.png', 6)
    await check('pngsuite/basn3p08.png', 2) // Palette ohne Transparenz wird RGB
    await check('pngsuite/tp1n3p08.png', 6) // Palette mit Alpha wird RGBA
})

test('Animiertes PNG wird nicht geöffnet', async () => {
    const actl = new Uint8Array([0, 0, 0, 2, 0, 0, 0, 0])
    const apng = withChunk(load('pngsuite/basn6a08.png'), 'acTL', actl)
    await assert.rejects(openImageSession(apng, { ext: 'png' }), e => e.code === 'animated')
})

test('Defektes PNG und SVG melden Fehler mit Code', async () => {
    const bytes = load('pngsuite/basn6a08.png')
    await assert.rejects(openImageSession(bytes.subarray(0, 60), { ext: 'png' }), e => e.code === 'png_invalid')
    const svg = new TextEncoder().encode('<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"/>')
    await assert.rejects(openImageSession(svg, { ext: 'svg' }), e => e.code === 'svg')
    await assert.rejects(openImageSession(new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8]), { ext: 'xyz' }), e => e.code === 'unsupported')
})

// ---------------------------------------------------------------------------
// Andere Formate: Erkennung und Metadaten mit echten JPEGs; die Kodierung selbst
// (JPEG/WebP schreiben, Browser-Dekodierung) braucht einen Browser mit Canvas
// und wird hier NICHT geprüft. Die Sitzung läuft mit einer Attrappe, die nur
// aufzeichnet, was sie bekommt — das prüft die Logik drumherum, nicht die Pixel.
// ---------------------------------------------------------------------------

test('Formate werden an den Bytes erkannt', () => {
    assert.equal(detectFormat(load('poi/51470-foto.jpeg'), 'png'), 'jpeg')
    assert.equal(detectFormat(load('pngsuite/basn0g01.png'), 'jpg'), 'png')
    assert.equal(detectFormat(new TextEncoder().encode('GIF89a......'), ''), 'gif')
    assert.equal(detectFormat(new TextEncoder().encode('BM......'), ''), 'bmp')
    assert.equal(detectFormat(new Uint8Array([0x49, 0x49, 0x2a, 0, 1, 2]), ''), 'tiff')
    assert.equal(detectFormat(new TextEncoder().encode('RIFF\0\0\0\0WEBPVP8 '), ''), 'webp')
    assert.equal(detectFormat(new Uint8Array([9, 9, 9, 9]), 'bmp'), 'bmp')
})

test('JPEG: Metadaten erkennen (EXIF/XMP/ICC) an echten und ergänzten Dateien', () => {
    assert.deepEqual(inspectJpeg(load('poi/VariousPictures-foto.jpeg')), { exif: false, xmp: false, icc: false })
    const seg = (marker, text) => {
        const body = Buffer.from(text, 'latin1')
        return Buffer.concat([Buffer.from([0xff, marker, (body.length + 2) >> 8, (body.length + 2) & 255]), body])
    }
    const jpg = load('poi/51470-foto.jpeg')
    const extra = Buffer.concat([seg(0xe1, 'Exif\0\0II*\0'), seg(0xe2, 'ICC_PROFILE\0\x01\x01')])
    const withMeta = new Uint8Array(Buffer.concat([Buffer.from(jpg.subarray(0, 2)), extra, Buffer.from(jpg.subarray(2))]))
    assert.deepEqual(inspectJpeg(withMeta), { exif: true, xmp: false, icc: true })
})

test('GIF: Einzelbild vs. Animation, WebP: Chunks', () => {
    // 1×1-GIF, ein Bild
    const frame = [0x2c, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 0x44, 1, 0]
    const head = [0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 0, 1, 0, 0x80, 0, 0, 0, 0, 0, 255, 255, 255]
    const one = new Uint8Array([...head, ...frame, 0x3b])
    const two = new Uint8Array([...head, ...frame, 0x21, 0xf9, 4, 0, 10, 0, 0, 0, ...frame, 0x3b])
    assert.equal(gifFrameCount(one), 1)
    assert.equal(gifFrameCount(two), 2)
    const riff = (...chunks) => {
        const body = Buffer.concat(chunks)
        const h = Buffer.alloc(12)
        h.write('RIFF', 0); h.writeUInt32LE(body.length + 4, 4); h.write('WEBP', 8)
        return new Uint8Array(Buffer.concat([h, body]))
    }
    const ch = (id, data) => { const h = Buffer.alloc(8); h.write(id, 0); h.writeUInt32LE(data.length, 4); return Buffer.concat([h, Buffer.from(data), data.length % 2 ? Buffer.alloc(1) : Buffer.alloc(0)]) }
    assert.equal(inspectWebp(riff(ch('VP8L', [1, 2, 3, 4]))).lossless, true)
    assert.equal(inspectWebp(riff(ch('VP8 ', [1, 2, 3, 4]))).lossless, false)
    const x = inspectWebp(riff(ch('VP8X', [0x02 | 0x08, 0, 0, 0, 0, 0, 0, 0, 0, 0]), ch('ANIM', [0, 0, 0, 0, 0, 0])))
    assert.equal(x.animated, true)
    assert.equal(x.exif, true)
})

/** Attrappe für den Browser: „dekodiert“ zu einem Verlaufsbild, „kodiert“ zu Platzhalterbytes */
function fakePlatform() {
    const calls = { decode: 0, encode: [] }
    return {
        calls,
        async decode() {
            calls.decode++
            const img = createImage(40, 30)
            for (let i = 0; i < 40 * 30; i++) img.data.set([i % 256, (i * 3) % 256, 90, 255], i * 4)
            return img
        },
        async encode(image, mime, quality) {
            calls.encode.push({ mime, quality, width: image.width, height: image.height })
            return new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3])
        },
    }
}

test('JPEG-Sitzung (Attrappe): ohne Änderung Originalbytes; Warnungen erst bei Änderung; PNG-Kopie verlustfrei', async () => {
    const bytes = load('poi/51470-foto.jpeg')
    const platform = fakePlatform()
    const s = await openImageSession(bytes, { ext: 'jpg', platform })
    assert.equal(s.format, 'jpeg')
    assert.deepEqual(s.warnings(), [])
    const r0 = await s.getBytes()
    assert.ok(same(r0.bytes, bytes))
    assert.equal(platform.calls.encode.length, 0, 'kein Neu-Kodieren ohne Änderung')

    s.push({ type: 'rotate', quarter: 1 })
    assert.ok(s.warnings().some(w => w.code === 'jpeg_recompress'))
    const r1 = await s.getBytes()
    assert.equal(platform.calls.encode.length, 1)
    assert.equal(platform.calls.encode[0].mime, 'image/jpeg')
    assert.ok(platform.calls.encode[0].quality >= 0.9, 'hohe Qualität')
    assert.deepEqual([platform.calls.encode[0].width, platform.calls.encode[0].height], [30, 40])
    assert.equal(r1.ext, undefined)

    // Als PNG-Kopie: Format wechselt, kein Verlustwarnung mehr, echtes PNG
    s.setAsPng(true)
    assert.ok(!s.warnings().some(w => w.code === 'jpeg_recompress'))
    const r2 = await s.getBytes()
    assert.equal(r2.ext, 'png')
    assert.equal(detectFormat(r2.bytes, ''), 'png')
    assert.deepEqual([decodePng(r2.bytes).image.width, decodePng(r2.bytes).image.height], [30, 40])
    assert.equal(platform.calls.encode.length, 1)

    // Gespeichert → neuer Ausgangsstand
    s.markSaved()
    assert.equal(s.isDirty(), false)
    assert.ok(same((await s.getBytes()).bytes, r2.bytes))
})

test('JPEG-Sitzung: EXIF/Profil-Verlust wird gemeldet, wenn Metadaten da sind', async () => {
    const seg = Buffer.from([0xff, 0xe1, 0, 10, 0x45, 0x78, 0x69, 0x66, 0, 0, 0, 0])
    const jpg = load('poi/51470-foto.jpeg')
    const withExif = new Uint8Array(Buffer.concat([Buffer.from(jpg.subarray(0, 2)), seg, Buffer.from(jpg.subarray(2))]))
    const s = await openImageSession(withExif, { ext: 'jpeg', platform: fakePlatform() })
    s.push({ type: 'flip', axis: 'h' })
    const w = s.warnings().find(x => x.code === 'metadata_lost')
    assert.ok(w && /exif/.test(w.detail))
})

test('Andere Formate (BMP): Warnung „Formatwechsel“ und Speichern als PNG; animiertes GIF wird abgelehnt', async () => {
    const platform = fakePlatform()
    const bmp = new Uint8Array([0x42, 0x4d, 0, 0, 0, 0, 0, 0])
    const s = await openImageSession(bmp, { ext: 'bmp', platform })
    assert.ok(s.warnings().some(w => w.code === 'format_converted' && w.detail === 'bmp'))
    s.push({ type: 'flip', axis: 'h' })
    const r = await s.getBytes()
    assert.equal(r.ext, 'png')
    assert.equal(detectFormat(r.bytes, ''), 'png')

    const head = [0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 0, 1, 0, 0x80, 0, 0, 0, 0, 0, 255, 255, 255]
    const frame = [0x2c, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 0x44, 1, 0]
    await assert.rejects(openImageSession(new Uint8Array([...head, ...frame, ...frame, 0x3b]), { ext: 'gif', platform }), e => e.code === 'animated')
})
