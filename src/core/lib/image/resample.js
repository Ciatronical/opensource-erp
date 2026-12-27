// src/core/lib/image/resample.js
//
// Skalieren und Drehen um beliebige Winkel. Verkleinern mittelt exakt über die
// überdeckte Fläche (Flächenmittelung), Vergrößern rechnet bikubisch
// (Catmull-Rom). Bilder mit Transparenz werden vormultipliziert gerechnet,
// damit an den Rändern keine fremden Farben durchscheinen.

import { hasAlpha, cloneImage, createImage } from './pixels.js'

/**
 * Gewichte für eine Achse
 *
 * @returns {{ first: Int32Array, count: Int32Array, offset: Int32Array, w: Float32Array }}
 */
function axisWeights(src, dst) {
    const first = new Int32Array(dst)
    const count = new Int32Array(dst)
    const offset = new Int32Array(dst)
    const list = []
    for (let i = 0; i < dst; i++) {
        offset[i] = list.length
        if (src === dst) {
            first[i] = i
            count[i] = 1
            list.push(1)
        } else if (dst < src) {
            // Flächenmittelung: Intervall [i*k, (i+1)*k) über die Quellpixel
            const k = src / dst
            const a = i * k
            const b = Math.min(src, (i + 1) * k)
            const j0 = Math.floor(a + 1e-9)
            const j1 = Math.min(src - 1, Math.ceil(b - 1e-9) - 1)
            first[i] = j0
            count[i] = j1 - j0 + 1
            let sum = 0
            const start = list.length
            for (let j = j0; j <= j1; j++) {
                const wgt = Math.min(b, j + 1) - Math.max(a, j)
                list.push(wgt)
                sum += wgt
            }
            for (let n = start; n < list.length; n++) list[n] /= sum
        } else {
            const pos = (i + 0.5) * (src / dst) - 0.5
            const j0 = Math.floor(pos) - 1
            first[i] = Math.max(0, j0)
            const lastIdx = Math.min(src - 1, j0 + 3)
            count[i] = lastIdx - first[i] + 1
            let sum = 0
            const start = list.length
            for (let j = first[i]; j <= lastIdx; j++) {
                const wgt = catmullRom(pos - j)
                list.push(wgt)
                sum += wgt
            }
            // Randpixel, die außerhalb liegen, fallen weg: Gewichte neu normieren
            for (let n = start; n < list.length; n++) list[n] /= sum
        }
    }
    return { first, count, offset, w: Float32Array.from(list) }
}

function catmullRom(x) {
    x = Math.abs(x)
    if (x < 1) return 1.5 * x * x * x - 2.5 * x * x + 1
    if (x < 2) return -0.5 * x * x * x + 2.5 * x * x - 4 * x + 2
    return 0
}

/**
 * Bild auf neue Größe bringen (Flächenmittelung beim Verkleinern, bikubisch beim Vergrößern)
 *
 * @param {{width:number,height:number,data:Uint8ClampedArray}} img
 * @param {number} width Zielbreite in Pixeln
 * @param {number} height Zielhöhe in Pixeln
 * @returns {{width:number,height:number,data:Uint8ClampedArray}} bei gleicher Größe eine Kopie
 */
export function resize(img, width, height) {
    width = Math.max(1, Math.round(width))
    height = Math.max(1, Math.round(height))
    if (width === img.width && height === img.height) return cloneImage(img)
    const alpha = hasAlpha(img)
    const sw = img.width
    const sh = img.height
    const src = img.data
    const hx = axisWeights(sw, width)
    const vy = axisWeights(sh, height)

    // Waagerecht: sh Zeilen × width Spalten × 4 Kanäle (Gleitkomma, vormultipliziert)
    const mid = new Float32Array(width * sh * 4)
    for (let y = 0; y < sh; y++) {
        const row = y * sw * 4
        for (let x = 0; x < width; x++) {
            let r = 0
            let g = 0
            let b = 0
            let a = 0
            const o = hx.offset[x]
            const f = hx.first[x]
            for (let n = 0; n < hx.count[x]; n++) {
                const wgt = hx.w[o + n]
                const p = row + (f + n) * 4
                if (alpha) {
                    const pa = src[p + 3] / 255
                    r += src[p] * pa * wgt
                    g += src[p + 1] * pa * wgt
                    b += src[p + 2] * pa * wgt
                    a += pa * wgt
                } else {
                    r += src[p] * wgt
                    g += src[p + 1] * wgt
                    b += src[p + 2] * wgt
                }
            }
            const q = (y * width + x) * 4
            mid[q] = r
            mid[q + 1] = g
            mid[q + 2] = b
            mid[q + 3] = a
        }
    }

    // Senkrecht
    const out = createImage(width, height)
    const dst = out.data
    for (let y = 0; y < height; y++) {
        const o = vy.offset[y]
        const f = vy.first[y]
        for (let x = 0; x < width; x++) {
            let r = 0
            let g = 0
            let b = 0
            let a = 0
            for (let n = 0; n < vy.count[y]; n++) {
                const wgt = vy.w[o + n]
                const p = ((f + n) * width + x) * 4
                r += mid[p] * wgt
                g += mid[p + 1] * wgt
                b += mid[p + 2] * wgt
                a += mid[p + 3] * wgt
            }
            const q = (y * width + x) * 4
            if (alpha) {
                if (a <= 0) {
                    dst[q + 3] = 0
                } else {
                    const aa = a > 1 ? 1 : a
                    dst[q] = r / a
                    dst[q + 1] = g / a
                    dst[q + 2] = b / a
                    dst[q + 3] = aa * 255
                }
            } else {
                dst[q] = r
                dst[q + 1] = g
                dst[q + 2] = b
                dst[q + 3] = 255
            }
        }
    }
    return out
}

/**
 * Größe des Bilds nach dem Begradigen um einen Winkel: das größte Rechteck mit
 * dem Seitenverhältnis des Originals, das ganz im gedrehten Bild liegt (keine
 * leeren Ecken).
 *
 * @param {number} width
 * @param {number} height
 * @param {number} degrees
 * @returns {{width: number, height: number}}
 */
export function straightenSize(width, height, degrees) {
    const t = Math.abs(degrees) * Math.PI / 180
    const c = Math.cos(t)
    const s = Math.sin(t)
    const k = Math.min(1, width / (width * c + height * s), height / (width * s + height * c))
    return { width: Math.max(1, Math.round(width * k)), height: Math.max(1, Math.round(height * k)) }
}

/**
 * Bild um einen kleinen Winkel drehen (Begradigen). Positiv = im Uhrzeigersinn.
 * Das Ergebnis ist auf das größte Rechteck ohne leere Ecken zugeschnitten
 * (siehe straightenSize), Abtastung bilinear.
 *
 * @param {{width:number,height:number,data:Uint8ClampedArray}} img
 * @param {number} degrees −45 bis 45
 */
export function rotateAngle(img, degrees) {
    if (!degrees) return img
    const { width: ow, height: oh } = straightenSize(img.width, img.height, degrees)
    const t = degrees * Math.PI / 180
    const c = Math.cos(t)
    const s = Math.sin(t)
    const sw = img.width
    const sh = img.height
    const src = img.data
    const alpha = hasAlpha(img)
    const out = createImage(ow, oh)
    const dst = out.data
    const cx = sw / 2
    const cy = sh / 2
    for (let y = 0; y < oh; y++) {
        const dy = y + 0.5 - oh / 2
        for (let x = 0; x < ow; x++) {
            const dx = x + 0.5 - ow / 2
            const fx = cx + dx * c + dy * s - 0.5
            const fy = cy - dx * s + dy * c - 0.5
            let x0 = Math.floor(fx)
            let y0 = Math.floor(fy)
            const tx = fx - x0
            const ty = fy - y0
            const x1 = Math.min(sw - 1, Math.max(0, x0 + 1))
            const y1 = Math.min(sh - 1, Math.max(0, y0 + 1))
            x0 = Math.min(sw - 1, Math.max(0, x0))
            y0 = Math.min(sh - 1, Math.max(0, y0))
            const p00 = (y0 * sw + x0) * 4
            const p10 = (y0 * sw + x1) * 4
            const p01 = (y1 * sw + x0) * 4
            const p11 = (y1 * sw + x1) * 4
            const w00 = (1 - tx) * (1 - ty)
            const w10 = tx * (1 - ty)
            const w01 = (1 - tx) * ty
            const w11 = tx * ty
            const q = (y * ow + x) * 4
            if (!alpha) {
                for (let k = 0; k < 3; k++) {
                    dst[q + k] = src[p00 + k] * w00 + src[p10 + k] * w10 + src[p01 + k] * w01 + src[p11 + k] * w11
                }
                dst[q + 3] = 255
            } else {
                const a00 = src[p00 + 3] * w00
                const a10 = src[p10 + 3] * w10
                const a01 = src[p01 + 3] * w01
                const a11 = src[p11 + 3] * w11
                const a = a00 + a10 + a01 + a11
                if (a > 0) {
                    for (let k = 0; k < 3; k++) {
                        dst[q + k] = (src[p00 + k] * a00 + src[p10 + k] * a10 + src[p01 + k] * a01 + src[p11 + k] * a11) / a
                    }
                }
                dst[q + 3] = a
            }
        }
    }
    return out
}
