// src/core/lib/image/pixels.js
//
// Pixelbilder als reine Daten: { width, height, data: Uint8ClampedArray (RGBA, nicht vormultipliziert) }.
// Kein Canvas, kein DOM — derselbe Code läuft im Browser, im Web Worker und unter Node.

/**
 * Leeres, transparentes Bild
 *
 * @param {number} width
 * @param {number} height
 * @returns {{width: number, height: number, data: Uint8ClampedArray}}
 */
export function createImage(width, height) {
    return { width, height, data: new Uint8ClampedArray(width * height * 4) }
}

/** Tiefe Kopie */
export function cloneImage(img) {
    return { width: img.width, height: img.height, data: new Uint8ClampedArray(img.data) }
}

/** Gibt es Pixel, die nicht deckend sind? */
export function hasAlpha(img) {
    const d = img.data
    for (let i = 3; i < d.length; i += 4) if (d[i] !== 255) return true
    return false
}

/** Sind alle Pixel grau (R = G = B)? */
export function isGray(img) {
    const d = img.data
    for (let i = 0; i < d.length; i += 4) if (d[i] !== d[i + 1] || d[i] !== d[i + 2]) return false
    return true
}

/** Pixelgleich? */
export function imagesEqual(a, b) {
    if (a.width !== b.width || a.height !== b.height) return false
    const x = a.data
    const y = b.data
    if (x.length !== y.length) return false
    for (let i = 0; i < x.length; i++) if (x[i] !== y[i]) return false
    return true
}

/**
 * Mittlere absolute Abweichung aller Kanäle (0–255) zweier gleich großer Bilder
 *
 * @param {boolean} [premultiplied] Farben mit Alpha gewichten: die Farbe unter
 *   völlig durchsichtigen Pixeln ist unsichtbar und zählt dann nicht mit
 * @returns {number} Infinity bei verschiedener Größe
 */
export function meanAbsDiff(a, b, premultiplied = false) {
    if (a.width !== b.width || a.height !== b.height) return Infinity
    let sum = 0
    for (let i = 0; i < a.data.length; i += 4) {
        if (premultiplied) {
            const wa = a.data[i + 3] / 255
            const wb = b.data[i + 3] / 255
            for (let k = 0; k < 3; k++) sum += Math.abs(a.data[i + k] * wa - b.data[i + k] * wb)
        } else {
            for (let k = 0; k < 3; k++) sum += Math.abs(a.data[i + k] - b.data[i + k])
        }
        sum += Math.abs(a.data[i + 3] - b.data[i + 3])
    }
    return sum / a.data.length
}

/** Auf 0–255 begrenzen und runden */
export function clamp8(v) {
    return v < 0 ? 0 : v > 255 ? 255 : Math.round(v)
}
