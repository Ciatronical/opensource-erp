// src/core/lib/image/ops.js
//
// Bildoperationen als reine Funktionen auf Pixeldaten. Keine verändert ihre
// Eingabe; ist eine Operation wirkungslos (neutrale Werte), geben sie das
// Eingabebild selbst zurück.
//
// Eine Operation als Datensatz (für Verlauf und Speichern):
//   { type: 'crop', x, y, width, height }
//   { type: 'rotate', quarter: 1 | 2 | 3 }          Vierteldrehungen im Uhrzeigersinn
//   { type: 'flip', axis: 'h' | 'v' }
//   { type: 'straighten', angle }                   Grad, −45 … 45
//   { type: 'resize', width, height }
//   { type: 'light', brightness, contrast }         −100 … 100
//   { type: 'color', saturation, temperature, tint, gamma }   −100 … 100, Gamma 0,1 … 3
//   { type: 'filter', name, amount }                grayscale | sepia | invert | blur | sharpen
//   { type: 'composite', x, y, layer: Bild }        Ebene mit Alpha auf das Bild legen
//   { type: 'draw', shape, color, width, a, b, points }   Pfeil, Ellipse, Rechteck, Freihandstrich (draw.js)
// Alle Pixelmaße beziehen sich auf die volle Auflösung. applyOp rechnet sie mit
// `scale` für eine verkleinerte Vorschau um.

import { createImage, cloneImage, hasAlpha, clamp8 } from './pixels.js'
import { resize, rotateAngle, straightenSize } from './resample.js'
import { drawShape, drawShapeInto } from './draw.js'

// ---------- Geometrie ----------

/**
 * Ausschnitt (Pixel exakt wie im Original)
 */
export function crop(img, x, y, width, height) {
    const x0 = Math.max(0, Math.min(img.width - 1, Math.round(x)))
    const y0 = Math.max(0, Math.min(img.height - 1, Math.round(y)))
    const w = Math.max(1, Math.min(img.width - x0, Math.round(width)))
    const h = Math.max(1, Math.min(img.height - y0, Math.round(height)))
    if (x0 === 0 && y0 === 0 && w === img.width && h === img.height) return img
    const out = createImage(w, h)
    for (let row = 0; row < h; row++) {
        const from = ((y0 + row) * img.width + x0) * 4
        out.data.set(img.data.subarray(from, from + w * 4), row * w * 4)
    }
    return out
}

/**
 * Um Vierteldrehungen im Uhrzeigersinn drehen (verlustfrei)
 *
 * @param {number} quarter 1 = 90°, 2 = 180°, 3 = 270° (negativ = gegen den Uhrzeigersinn)
 */
export function rotate90(img, quarter) {
    const q = ((Math.round(quarter) % 4) + 4) % 4
    if (q === 0) return img
    const { width: w, height: h } = img
    const src = img.data
    const out = q === 2 ? createImage(w, h) : createImage(h, w)
    const dst = out.data
    for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
            let nx
            let ny
            if (q === 1) { nx = h - 1 - y; ny = x } else if (q === 2) { nx = w - 1 - x; ny = h - 1 - y } else { nx = y; ny = w - 1 - x }
            const to = (ny * out.width + nx) * 4
            const from = (y * w + x) * 4
            dst[to] = src[from]
            dst[to + 1] = src[from + 1]
            dst[to + 2] = src[from + 2]
            dst[to + 3] = src[from + 3]
        }
    }
    return out
}

/**
 * Spiegeln
 *
 * @param {'h'|'v'} axis 'h' = links/rechts, 'v' = oben/unten
 */
export function flip(img, axis) {
    const { width: w, height: h } = img
    const out = createImage(w, h)
    const src = img.data
    const dst = out.data
    for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
            const from = (y * w + x) * 4
            const to = axis === 'v' ? ((h - 1 - y) * w + x) * 4 : (y * w + (w - 1 - x)) * 4
            dst[to] = src[from]
            dst[to + 1] = src[from + 1]
            dst[to + 2] = src[from + 2]
            dst[to + 3] = src[from + 3]
        }
    }
    return out
}

export { resize, rotateAngle, straightenSize }

// ---------- Helligkeit, Kontrast, Farbe ----------

function applyLut3(img, lutR, lutG, lutB) {
    const out = cloneImage(img)
    const d = out.data
    for (let i = 0; i < d.length; i += 4) {
        if (lutR) d[i] = lutR[d[i]]
        if (lutG) d[i + 1] = lutG[d[i + 1]]
        if (lutB) d[i + 2] = lutB[d[i + 2]]
    }
    return out
}

/**
 * Helligkeit und Kontrast
 *
 * @param {number} brightness −100 … 100 (±100 = ±255 Stufen)
 * @param {number} contrast −100 … 100
 */
export function brightnessContrast(img, brightness = 0, contrast = 0) {
    if (!brightness && !contrast) return img
    const c = contrast * 2.55
    const f = (259 * (c + 255)) / (255 * (259 - c))
    const add = brightness * 2.55
    const lut = new Uint8ClampedArray(256)
    for (let v = 0; v < 256; v++) lut[v] = clamp8(f * (v - 128) + 128 + add)
    return applyLut3(img, lut, lut, lut)
}

/**
 * Farbkorrektur: Farbtemperatur, Tönung, Gamma, danach Sättigung
 *
 * @param {object} o
 * @param {number} o.saturation −100 (Graustufen) … 100 (doppelt)
 * @param {number} o.temperature −100 (kühl, blau) … 100 (warm, gelb-rot)
 * @param {number} o.tint −100 (grün) … 100 (magenta)
 * @param {number} o.gamma 0,1 … 3; über 1 wird das Bild heller
 */
export function colorAdjust(img, { saturation = 0, temperature = 0, tint = 0, gamma = 1 } = {}) {
    let out = img
    if (temperature || tint || gamma !== 1) {
        const gains = [1 + 0.3 * temperature / 100, 1 - 0.3 * tint / 100, 1 - 0.3 * temperature / 100]
        const luts = gains.map(gain => {
            if (gain === 1 && gamma === 1) return null
            const lut = new Uint8ClampedArray(256)
            for (let v = 0; v < 256; v++) {
                const x = Math.min(1, Math.max(0, v * gain / 255))
                lut[v] = clamp8(255 * (gamma === 1 ? x : Math.pow(x, 1 / gamma)))
            }
            return lut
        })
        out = applyLut3(img, luts[0], luts[1], luts[2])
    }
    if (saturation) {
        const k = 1 + saturation / 100
        const res = out === img ? cloneImage(img) : out
        const d = res.data
        for (let i = 0; i < d.length; i += 4) {
            const l = 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2]
            d[i] = clamp8(l + k * (d[i] - l))
            d[i + 1] = clamp8(l + k * (d[i + 1] - l))
            d[i + 2] = clamp8(l + k * (d[i + 2] - l))
        }
        out = res
    }
    return out
}

// ---------- Filter ----------

/** Graustufen (Gewichte 0,299 / 0,587 / 0,114), Alpha bleibt */
export function grayscale(img) {
    const out = cloneImage(img)
    const d = out.data
    for (let i = 0; i < d.length; i += 4) {
        const g = Math.floor((299 * d[i] + 587 * d[i + 1] + 114 * d[i + 2] + 500) / 1000)
        d[i] = d[i + 1] = d[i + 2] = g
    }
    return out
}

/** Sepia (übliche Matrix), Alpha bleibt */
export function sepia(img) {
    const out = cloneImage(img)
    const d = out.data
    for (let i = 0; i < d.length; i += 4) {
        const r = d[i]
        const g = d[i + 1]
        const b = d[i + 2]
        d[i] = clamp8(0.393 * r + 0.769 * g + 0.189 * b)
        d[i + 1] = clamp8(0.349 * r + 0.686 * g + 0.168 * b)
        d[i + 2] = clamp8(0.272 * r + 0.534 * g + 0.131 * b)
    }
    return out
}

/** Farben umkehren, Alpha bleibt */
export function invert(img) {
    const out = cloneImage(img)
    const d = out.data
    for (let i = 0; i < d.length; i += 4) {
        d[i] = 255 - d[i]
        d[i + 1] = 255 - d[i + 1]
        d[i + 2] = 255 - d[i + 2]
    }
    return out
}

/** Gleitender Mittelwert über 2r+1 Werte, Ränder werden fortgesetzt (in place) */
function boxLine(line, n, r, tmp) {
    const len = n + 2 * r
    for (let i = 0; i < r; i++) tmp[i] = line[0]
    for (let i = 0; i < n; i++) tmp[r + i] = line[i]
    for (let i = 0; i < r; i++) tmp[r + n + i] = line[n - 1]
    const size = 2 * r + 1
    let sum = 0
    for (let i = 0; i < size; i++) sum += tmp[i]
    line[0] = sum / size
    for (let i = 1; i < n; i++) {
        sum += tmp[i + 2 * r] - tmp[i - 1]
        line[i] = sum / size
    }
    return len
}

function boxPlane(plane, w, h, r, passes) {
    const row = new Float32Array(w)
    const col = new Float32Array(h)
    const tmp = new Float64Array(Math.max(w, h) + 2 * r)
    for (let p = 0; p < passes; p++) {
        for (let y = 0; y < h; y++) {
            const o = y * w
            for (let x = 0; x < w; x++) row[x] = plane[o + x]
            boxLine(row, w, r, tmp)
            for (let x = 0; x < w; x++) plane[o + x] = row[x]
        }
        for (let x = 0; x < w; x++) {
            for (let y = 0; y < h; y++) col[y] = plane[y * w + x]
            boxLine(col, h, r, tmp)
            for (let y = 0; y < h; y++) plane[y * w + x] = col[y]
        }
    }
}

function blurRgb(img, r, passes) {
    const { width: w, height: h } = img
    const n = w * h
    const src = img.data
    const out = cloneImage(img)
    const dst = out.data
    const alpha = hasAlpha(img)
    const plane = new Float32Array(n)
    let weight = null
    if (alpha) {
        weight = new Float32Array(n)
        for (let i = 0; i < n; i++) weight[i] = src[i * 4 + 3]
        boxPlane(weight, w, h, r, passes)
    }
    for (let c = 0; c < 3; c++) {
        for (let i = 0; i < n; i++) plane[i] = alpha ? src[i * 4 + c] * src[i * 4 + 3] : src[i * 4 + c]
        boxPlane(plane, w, h, r, passes)
        for (let i = 0; i < n; i++) {
            if (!alpha) dst[i * 4 + c] = plane[i]
            else if (weight[i] > 1e-6) dst[i * 4 + c] = plane[i] / weight[i]
        }
    }
    return out
}

/**
 * Mittelwert-Weichzeichner mit quadratischem Fenster (2·radius+1)², ein
 * Durchgang, Ränder werden fortgesetzt. Alpha bleibt unverändert; Pixel mit
 * Transparenz zählen nach ihrem Alpha.
 *
 * @param {number} radius ganze Pixel ≥ 1
 */
export function boxBlur(img, radius) {
    const r = Math.round(radius)
    if (r < 1) return img
    return blurRgb(img, r, 1)
}

/**
 * Weichzeichnen, annähernd gaußförmig (drei Mittelwert-Durchgänge)
 *
 * @param {number} sigma Stärke in Pixeln (Standardabweichung)
 */
export function blur(img, sigma) {
    if (!(sigma > 0)) return img
    const r = Math.round((Math.sqrt(4 * sigma * sigma + 1) - 1) / 2)
    if (r < 1) return img
    return blurRgb(img, r, 3)
}

/**
 * Schärfen (Unscharf maskieren)
 *
 * @param {number} amount 0 … 5; 1 = Standard
 * @param {number} sigma Radius der Maske in Pixeln
 */
export function sharpen(img, amount = 1, sigma = 1) {
    if (!amount) return img
    const soft = blur(img, sigma)
    if (soft === img) return img
    const out = cloneImage(img)
    const d = out.data
    const s = soft.data
    for (let i = 0; i < d.length; i += 4) {
        d[i] = clamp8(d[i] + amount * (d[i] - s[i]))
        d[i + 1] = clamp8(d[i + 1] + amount * (d[i + 1] - s[i + 1]))
        d[i + 2] = clamp8(d[i + 2] + amount * (d[i + 2] - s[i + 2]))
    }
    return out
}

// ---------- Ebene darüberlegen ----------

/**
 * Ebene mit Alpha auf das Bild legen („source over“, nicht vormultipliziert
 * gerechnet), ragt die Ebene über den Rand, wird abgeschnitten.
 *
 * @param {{width:number,height:number,data:Uint8ClampedArray}} img
 * @param {{width:number,height:number,data:Uint8ClampedArray}} layer
 * @param {number} x linke Kante der Ebene im Bild
 * @param {number} y obere Kante der Ebene im Bild
 */
export function composite(img, layer, x, y) {
    x = Math.round(x)
    y = Math.round(y)
    const out = cloneImage(img)
    const dst = out.data
    const src = layer.data
    for (let ly = 0; ly < layer.height; ly++) {
        const iy = y + ly
        if (iy < 0 || iy >= img.height) continue
        for (let lx = 0; lx < layer.width; lx++) {
            const ix = x + lx
            if (ix < 0 || ix >= img.width) continue
            const p = (ly * layer.width + lx) * 4
            const la = src[p + 3] / 255
            if (la === 0) continue
            const q = (iy * img.width + ix) * 4
            const ba = dst[q + 3] / 255
            const oa = la + ba * (1 - la)
            if (la === 1) {
                dst[q] = src[p]
                dst[q + 1] = src[p + 1]
                dst[q + 2] = src[p + 2]
                dst[q + 3] = 255
                continue
            }
            for (let k = 0; k < 3; k++) {
                dst[q + k] = (src[p + k] * la + dst[q + k] * ba * (1 - la)) / oa
            }
            dst[q + 3] = oa * 255
        }
    }
    return out
}

// ---------- Verteiler ----------

/**
 * Größe nach einer Operation (ohne Pixel zu rechnen), in voller Auflösung
 *
 * @returns {{width:number,height:number}}
 */
export function outputSize(op, width, height) {
    switch (op.type) {
        case 'crop': {
            const x0 = Math.max(0, Math.min(width - 1, Math.round(op.x)))
            const y0 = Math.max(0, Math.min(height - 1, Math.round(op.y)))
            return {
                width: Math.max(1, Math.min(width - x0, Math.round(op.width))),
                height: Math.max(1, Math.min(height - y0, Math.round(op.height))),
            }
        }
        case 'rotate': return (Math.round(op.quarter) % 2 + 2) % 2 ? { width: height, height: width } : { width, height }
        case 'straighten': return op.angle ? straightenSize(width, height, op.angle) : { width, height }
        case 'resize': return { width: Math.max(1, Math.round(op.width)), height: Math.max(1, Math.round(op.height)) }
        default: return { width, height }
    }
}

/**
 * Eine Operation anwenden
 *
 * @param {{width:number,height:number,data:Uint8ClampedArray}} img
 * @param {object} op Operation (siehe Kopf der Datei)
 * @param {number} scale Maßstab des Bilds gegenüber der vollen Auflösung (1 = voll; für Vorschauen < 1)
 */
export function applyOp(img, op, scale = 1) {
    const s = scale
    switch (op.type) {
        case 'crop': {
            if (s === 1) return crop(img, op.x, op.y, op.width, op.height)
            const x0 = Math.max(0, Math.min(img.width - 1, Math.round(op.x * s)))
            const y0 = Math.max(0, Math.min(img.height - 1, Math.round(op.y * s)))
            const x1 = Math.max(x0 + 1, Math.min(img.width, Math.round((op.x + op.width) * s)))
            const y1 = Math.max(y0 + 1, Math.min(img.height, Math.round((op.y + op.height) * s)))
            return crop(img, x0, y0, x1 - x0, y1 - y0)
        }
        case 'rotate': return rotate90(img, op.quarter)
        case 'flip': return flip(img, op.axis)
        case 'straighten': return rotateAngle(img, op.angle)
        case 'resize': return resize(img, op.width * s, op.height * s)
        case 'light': return brightnessContrast(img, op.brightness, op.contrast)
        case 'color': return colorAdjust(img, op)
        case 'filter':
            switch (op.name) {
                case 'grayscale': return grayscale(img)
                case 'sepia': return sepia(img)
                case 'invert': return invert(img)
                case 'blur': return blur(img, (op.amount ?? 2) * s)
                case 'sharpen': return sharpen(img, op.amount ?? 1, Math.max(0.5, s))
                default: throw new Error('Unbekannter Filter: ' + op.name)
            }
        case 'composite': {
            if (s === 1) return composite(img, op.layer, op.x, op.y)
            const layer = resize(op.layer, op.layer.width * s, op.layer.height * s)
            return composite(img, layer, op.x * s, op.y * s)
        }
        case 'draw': return drawShape(img, op, s)
        default: throw new Error('Unbekannte Operation: ' + op.type)
    }
}

/**
 * Operationsliste der Reihe nach anwenden
 *
 * @param {object[]} ops
 * @param {number} scale siehe applyOp
 * @param {(done: number, total: number) => void} [onProgress]
 */
export function applyOps(img, ops, scale = 1, onProgress) {
    let cur = img
    let owned = false
    for (let i = 0; i < ops.length; i++) {
        ;[cur, owned] = applyStep(cur, owned, ops[i], scale)
        if (onProgress) onProgress(i + 1, ops.length)
    }
    return cur
}

/**
 * Ein Schritt einer Operationsliste. Zeichnungen (viele kleine Striche auf einem
 * großen Foto) gehen direkt in das Zwischenbild, statt es jedes Mal zu kopieren —
 * aber nur, wenn das Zwischenbild in dieser Liste entstanden ist (`owned`); das
 * Bild des Aufrufers wird nie verändert.
 *
 * @returns {[object, boolean]} neues Bild und ob es der Liste gehört
 */
function applyStep(cur, owned, op, scale) {
    if (op.type === 'draw' && owned) return [drawShapeInto(cur, op, scale), true]
    const next = applyOp(cur, op, scale)
    return [next, owned || next !== cur]
}

/**
 * Wie applyOps, gibt aber zwischen den Schritten die Oberfläche frei
 * (wenn kein Web Worker zur Verfügung steht).
 */
export async function applyOpsAsync(img, ops, scale = 1, onProgress) {
    let cur = img
    let owned = false
    for (let i = 0; i < ops.length; i++) {
        await new Promise(resolve => setTimeout(resolve, 0))
        ;[cur, owned] = applyStep(cur, owned, ops[i], scale)
        if (onProgress) onProgress(i + 1, ops.length)
    }
    return cur
}
