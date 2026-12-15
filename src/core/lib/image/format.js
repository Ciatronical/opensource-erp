// src/core/lib/image/format.js
//
// Dateiformat an den Anfangsbytes erkennen und die Metadaten prüfen, damit
// der Editor ehrlich warnen kann (Verlust von EXIF/Profil, Animation).

const ascii = (bytes, from, len) => String.fromCharCode(...bytes.subarray(from, from + len))

/** MIME-Typ je Format */
export const MIME = { png: 'image/png', jpeg: 'image/jpeg', webp: 'image/webp', gif: 'image/gif', bmp: 'image/bmp', tiff: 'image/tiff', avif: 'image/avif' }

/**
 * Format erkennen (Magic Bytes vor Dateiendung)
 *
 * @param {Uint8Array} bytes
 * @param {string} [ext] Dateiendung als Rückfall
 * @returns {'png'|'jpeg'|'webp'|'gif'|'bmp'|'tiff'|'avif'|'svg'|'unknown'}
 */
export function detectFormat(bytes, ext = '') {
    const b = bytes
    if (b.length >= 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return 'png'
    if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return 'jpeg'
    if (b.length >= 6 && ascii(b, 0, 4) === 'GIF8') return 'gif'
    if (b.length >= 12 && ascii(b, 0, 4) === 'RIFF' && ascii(b, 8, 4) === 'WEBP') return 'webp'
    if (b.length >= 2 && b[0] === 0x42 && b[1] === 0x4d) return 'bmp'
    if (b.length >= 4 && ((b[0] === 0x49 && b[1] === 0x49 && b[2] === 0x2a && b[3] === 0) || (b[0] === 0x4d && b[1] === 0x4d && b[2] === 0 && b[3] === 0x2a))) return 'tiff'
    if (b.length >= 12 && ascii(b, 4, 4) === 'ftyp' && /avif|avis/.test(ascii(b, 8, 4))) return 'avif'
    const head = ascii(b, 0, Math.min(b.length, 1024)).toLowerCase()
    if (head.includes('<svg') || ext === 'svg') return 'svg'
    const map = { jpg: 'jpeg', jpeg: 'jpeg', png: 'png', webp: 'webp', gif: 'gif', bmp: 'bmp', tif: 'tiff', tiff: 'tiff', avif: 'avif' }
    return map[ext] || 'unknown'
}

/**
 * JPEG-Segmente auf Metadaten prüfen
 *
 * @returns {{ exif: boolean, xmp: boolean, icc: boolean }}
 */
export function inspectJpeg(bytes) {
    const out = { exif: false, xmp: false, icc: false }
    let p = 2
    while (p + 4 <= bytes.length && bytes[p] === 0xff) {
        const marker = bytes[p + 1]
        if (marker === 0xda || marker === 0xd9) break
        if (marker === 0xff) { p++; continue }
        const len = (bytes[p + 2] << 8) | bytes[p + 3]
        if (marker === 0xe1) {
            const id = ascii(bytes, p + 4, 29)
            if (id.startsWith('Exif')) out.exif = true
            else if (id.startsWith('http://ns.adobe.com/xap')) out.xmp = true
        } else if (marker === 0xe2 && ascii(bytes, p + 4, 11) === 'ICC_PROFILE') {
            out.icc = true
        }
        p += 2 + len
    }
    return out
}

/**
 * GIF: Anzahl der Einzelbilder
 */
export function gifFrameCount(bytes) {
    let p = 13
    if (bytes[10] & 0x80) p += 3 * (1 << ((bytes[10] & 7) + 1))
    let frames = 0
    const skipBlocks = () => {
        while (p < bytes.length && bytes[p] !== 0) p += bytes[p] + 1
        p++
    }
    while (p < bytes.length) {
        const kind = bytes[p++]
        if (kind === 0x3b) break
        if (kind === 0x21) {
            p++
            skipBlocks()
        } else if (kind === 0x2c) {
            frames++
            const flags = bytes[p + 8]
            p += 9
            if (flags & 0x80) p += 3 * (1 << ((flags & 7) + 1))
            p++
            skipBlocks()
        } else break
    }
    return frames
}

/**
 * WebP-Chunks lesen
 *
 * @returns {{ animated: boolean, lossless: boolean, alpha: boolean, exif: boolean, xmp: boolean, icc: boolean }}
 */
export function inspectWebp(bytes) {
    const out = { animated: false, lossless: false, alpha: false, exif: false, xmp: false, icc: false }
    let p = 12
    while (p + 8 <= bytes.length) {
        const id = ascii(bytes, p, 4)
        const size = bytes[p + 4] | (bytes[p + 5] << 8) | (bytes[p + 6] << 16) | (bytes[p + 7] << 24)
        if (id === 'VP8X') {
            const f = bytes[p + 8]
            out.animated = !!(f & 0x02)
            out.alpha = !!(f & 0x10)
            out.exif = !!(f & 0x08)
            out.xmp = !!(f & 0x04)
            out.icc = !!(f & 0x20)
        } else if (id === 'ANIM' || id === 'ANMF') out.animated = true
        else if (id === 'VP8L') out.lossless = true
        else if (id === 'EXIF') out.exif = true
        else if (id === 'XMP ') out.xmp = true
        else if (id === 'ICCP') out.icc = true
        p += 8 + size + (size & 1)
    }
    return out
}
