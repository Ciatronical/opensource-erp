// src/core/lib/image/png.js
//
// PNG lesen und schreiben mit fast-png — nicht über Canvas, denn Canvas
// multipliziert Alpha vor und verändert halbtransparente Pixel. Gelesen wird
// alles (Graustufen, Palette, 1–16 Bit, Interlace, Transparenz), das Bild
// liegt danach als RGBA mit 8 Bit je Kanal vor. Beim Schreiben bleiben
// Farbprofil, Gamma und Textchunks als Originalbytes erhalten.

import { decode, encode } from 'fast-png'
import { unzlibSync } from 'fflate'
import { isGray, hasAlpha } from './pixels.js'

/** Chunks, die unverändert in die neue Datei übernommen werden */
const KEEP = new Set(['iCCP', 'sRGB', 'gAMA', 'cHRM', 'pHYs', 'tEXt', 'zTXt', 'iTXt', 'eXIf', 'cICP', 'mDCV', 'cLLI'])
/** Chunks, die zum Bildaufbau gehören und neu geschrieben werden */
const STRUCTURAL = new Set(['IHDR', 'PLTE', 'IDAT', 'IEND', 'tRNS'])

function u32(b, p) {
    return ((b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3]) >>> 0
}

/**
 * Chunks einer PNG-Datei auflisten
 *
 * @returns {{ type: string, start: number, end: number }[]} start/end = Bytebereich inklusive Länge, Typ und CRC
 */
export function listChunks(bytes) {
    const out = []
    let p = 8
    while (p + 12 <= bytes.length) {
        const len = u32(bytes, p)
        const type = String.fromCharCode(bytes[p + 4], bytes[p + 5], bytes[p + 6], bytes[p + 7])
        const end = p + 12 + len
        if (end > bytes.length) break
        out.push({ type, start: p, end })
        p = end
        if (type === 'IEND') break
    }
    return out
}


/**
 * Interlace-PNG (Adam7) mit weniger als 8 Bit je Pixel: fast-png packt diese
 * Fälle falsch aus, daher hier selbst lesen (Graustufen und Palette).
 *
 * @returns {{width:number,height:number,depth:number,channels:1,data:Uint8Array,palette?:number[][],transparency?:Uint16Array}}
 *   `data` enthält je Pixel einen ausgepackten Wert
 */
function decodeInterlacedLowDepth(bytes, chunks) {
    const ihdr = bytes.subarray(chunks[0].start + 8)
    const width = u32(ihdr, 0)
    const height = u32(ihdr, 4)
    const depth = ihdr[8]
    const colorType = ihdr[9]
    const parts = []
    let palette
    let transparency
    for (const c of chunks) {
        const body = bytes.subarray(c.start + 8, c.end - 4)
        if (c.type === 'IDAT') parts.push(body)
        else if (c.type === 'PLTE') {
            palette = []
            for (let i = 0; i + 2 < body.length; i += 3) palette.push([body[i], body[i + 1], body[i + 2]])
        } else if (c.type === 'tRNS') {
            if (colorType === 3 && palette) {
                for (let i = 0; i < palette.length; i++) palette[i].push(i < body.length ? body[i] : 255)
            } else if (colorType === 0 && body.length >= 2) {
                transparency = Uint16Array.of((body[0] << 8) | body[1])
            }
        }
    }
    let total = 0
    for (const p of parts) total += p.length
    const joined = new Uint8Array(total)
    let o = 0
    for (const p of parts) { joined.set(p, o); o += p.length }
    const raw = unzlibSync(joined)
    const out = new Uint8Array(width * height)
    const passes = [[0, 0, 8, 8], [4, 0, 8, 8], [0, 4, 4, 8], [2, 0, 4, 4], [0, 2, 2, 4], [1, 0, 2, 2], [0, 1, 1, 2]]
    const maxv = (1 << depth) - 1
    let pos = 0
    for (const [x0, y0, dx, dy] of passes) {
        const pw = Math.ceil((width - x0) / dx)
        const ph = Math.ceil((height - y0) / dy)
        if (pw <= 0 || ph <= 0) continue
        const stride = Math.ceil(pw * depth / 8)
        let prev = new Uint8Array(stride)
        for (let y = 0; y < ph; y++) {
            const filter = raw[pos++]
            const line = raw.slice(pos, pos + stride)
            pos += stride
            // Bei < 8 Bit arbeitet der Filter auf Bytes (Abstand 1)
            for (let i = 0; i < stride; i++) {
                const a = i > 0 ? line[i - 1] : 0
                const b = prev[i]
                const c = i > 0 ? prev[i - 1] : 0
                let add = 0
                if (filter === 1) add = a
                else if (filter === 2) add = b
                else if (filter === 3) add = (a + b) >> 1
                else if (filter === 4) {
                    const pa = Math.abs(b - c)
                    const pb = Math.abs(a - c)
                    const pc = Math.abs(a + b - 2 * c)
                    add = pa <= pb && pa <= pc ? a : pb <= pc ? b : c
                }
                line[i] = (line[i] + add) & 255
            }
            for (let x = 0; x < pw; x++) {
                const bit = x * depth
                const v = (line[bit >> 3] >> (8 - depth - (bit & 7))) & maxv
                out[(y0 + y * dy) * width + x0 + x * dx] = v
            }
            prev = line
        }
    }
    return { width, height, depth, channels: 1, data: out, palette, transparency, unpacked: true }
}

/**
 * PNG lesen
 *
 * @param {Uint8Array} bytes
 * @returns {{
 *   image: {width:number,height:number,data:Uint8ClampedArray},
 *   meta: object,
 *   warnings: {code:string,count?:number,detail?:string,when:'always'|'changed'}[]
 * }}
 *   `warnings` gelten, sobald das Bild verändert gespeichert wird (when 'changed').
 * @throws {Error} code 'animated' bei animierten PNG, 'png_invalid' bei defekten Dateien
 */
export function decodePng(bytes) {
    const chunks = listChunks(bytes)
    if (chunks.some(c => c.type === 'acTL')) {
        throw Object.assign(new Error('Animiertes PNG'), { code: 'animated' })
    }
    let dec
    try {
        const hdr0 = bytes.subarray(chunks[0].start + 8)
        dec = hdr0[12] === 1 && hdr0[8] < 8 ? decodeInterlacedLowDepth(bytes, chunks) : decode(bytes)
    } catch (e) {
        throw Object.assign(new Error('PNG nicht lesbar: ' + (e && e.message)), { code: 'png_invalid', cause: e })
    }
    const { width, height, depth, channels, palette, transparency } = dec
    const hdr = bytes.subarray(chunks[0].start + 8)
    const colorType = hdr[9]
    const interlaced = hdr[12] === 1
    const n = width * height
    const out = new Uint8ClampedArray(n * 4)
    const maxv = (1 << depth) - 1

    // Rohwerte je Kanal (bei < 8 Bit auspacken)
    let raw = dec.data
    if (depth < 8 && !dec.unpacked) {
        const stride = Math.ceil(width * depth / 8)
        const un = new Uint8Array(n)
        for (let y = 0; y < height; y++) {
            for (let x = 0; x < width; x++) {
                const bit = x * depth
                un[y * width + x] = (raw[y * stride + (bit >> 3)] >> (8 - depth - (bit & 7))) & maxv
            }
        }
        raw = un
    }
    const to8 = depth === 8 ? v => v : depth === 16 ? v => Math.round(v / 257) : v => Math.round(v * 255 / maxv)

    if (colorType === 3) {
        if (!palette) throw Object.assign(new Error('PNG ohne Palette'), { code: 'png_invalid' })
        for (let i = 0; i < n; i++) {
            const c = palette[raw[i]] || [0, 0, 0]
            out[i * 4] = c[0]
            out[i * 4 + 1] = c[1]
            out[i * 4 + 2] = c[2]
            out[i * 4 + 3] = c.length > 3 ? c[3] : 255
        }
    } else if (colorType === 0 || colorType === 4) {
        const key = colorType === 0 && transparency && transparency.length ? transparency[0] : -1
        for (let i = 0; i < n; i++) {
            const g = to8(raw[i * channels])
            out[i * 4] = out[i * 4 + 1] = out[i * 4 + 2] = g
            out[i * 4 + 3] = colorType === 4 ? to8(raw[i * 2 + 1]) : raw[i] === key ? 0 : 255
        }
    } else {
        const key = colorType === 2 && transparency && transparency.length >= 3 ? transparency : null
        for (let i = 0; i < n; i++) {
            const o = i * channels
            out[i * 4] = to8(raw[o])
            out[i * 4 + 1] = to8(raw[o + 1])
            out[i * 4 + 2] = to8(raw[o + 2])
            out[i * 4 + 3] = colorType === 6 ? to8(raw[o + 3])
                : key && raw[o] === key[0] && raw[o + 1] === key[1] && raw[o + 2] === key[2] ? 0 : 255
        }
    }

    const keep = chunks.filter(c => KEEP.has(c.type))
    const lost = chunks.filter(c => !KEEP.has(c.type) && !STRUCTURAL.has(c.type)).map(c => c.type)
    const iccChunk = dec.iccEmbeddedProfile
    const warnings = []
    if (depth === 16) warnings.push({ code: 'png_16bit_reduced', when: 'changed' })
    if (colorType === 3) warnings.push({ code: 'png_palette_expanded', when: 'changed' })
    if (colorType !== 3 && depth < 8) warnings.push({ code: 'png_depth_changed', detail: String(depth), when: 'changed' })
    if (lost.length) warnings.push({ code: 'png_chunks_dropped', count: lost.length, detail: [...new Set(lost)].join(', '), when: 'changed' })

    return {
        image: { width, height, data: out },
        meta: {
            depth,
            colorType,
            interlaced,
            gray: colorType === 0 || colorType === 4,
            bytes,
            keep,
            iccSpace: iccChunk ? String.fromCharCode(...iccChunk.profile.subarray(16, 20)) : null,
        },
        warnings,
    }
}

/**
 * PNG schreiben: Farbmodell so knapp wie ohne Verlust möglich (Graustufen nur,
 * wenn die Quelle grau war und es noch ist; Alpha nur, wenn nötig), Interlace
 * wie in der Quelle, Profil-/Gamma-/Textchunks aus der Quelle übernommen.
 *
 * @param {{width:number,height:number,data:Uint8ClampedArray}} img
 * @param {object} [meta] meta aus decodePng (fehlt bei Bildern aus anderen Formaten)
 * @returns {{ bytes: Uint8Array, warnings: {code:string,detail?:string}[] }}
 */
export function encodePng(img, meta) {
    const warnings = []
    const { width, height, data } = img
    const n = width * height
    const gray = !!(meta && meta.gray) && isGray(img)
    const alpha = hasAlpha(img)
    const channels = (gray ? 1 : 3) + (alpha ? 1 : 0)
    const px = new Uint8Array(n * channels)
    for (let i = 0; i < n; i++) {
        const s = i * 4
        if (gray) {
            px[i * channels] = data[s]
            if (alpha) px[i * channels + 1] = data[s + 3]
        } else {
            px[i * channels] = data[s]
            px[i * channels + 1] = data[s + 1]
            px[i * channels + 2] = data[s + 2]
            if (alpha) px[i * channels + 3] = data[s + 3]
        }
    }
    const base = encode(
        { width, height, data: px, depth: 8, channels },
        { interlace: meta && meta.interlaced ? 'Adam7' : undefined, zlib: { level: 6 } },
    )
    if (!meta || !meta.keep.length) return { bytes: base, warnings }

    // Übernommene Chunks direkt hinter IHDR einsetzen
    let drop = null
    const model = gray ? 'GRAY' : 'RGB '
    const parts = []
    let total = 0
    for (const c of meta.keep) {
        if (c.type === 'iCCP' && meta.iccSpace && meta.iccSpace !== model && (meta.iccSpace === 'GRAY' || meta.iccSpace === 'RGB ')) {
            drop = meta.iccSpace
            continue
        }
        const part = meta.bytes.subarray(c.start, c.end)
        parts.push(part)
        total += part.length
    }
    if (drop) warnings.push({ code: 'png_profile_dropped', detail: drop.trim() })
    const ihdrEnd = 8 + 12 + 13
    const out = new Uint8Array(base.length + total)
    out.set(base.subarray(0, ihdrEnd), 0)
    let p = ihdrEnd
    for (const part of parts) {
        out.set(part, p)
        p += part.length
    }
    out.set(base.subarray(ihdrEnd), p)
    return { bytes: out, warnings }
}
