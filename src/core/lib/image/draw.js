// src/core/lib/image/draw.js
//
// Markieren und Malen: Pfeil, Ellipse, Rechteck und Freihandstrich als reine
// Rechnung auf Pixeldaten (kein Canvas) — derselbe Code zeichnet die Vorschau,
// rechnet im Web Worker die volle Auflösung und läuft in den Tests unter Node.
//
// Eine Zeichnung als Operation (alle Maße in Pixeln der vollen Auflösung):
//   { type: 'draw', shape: 'arrow' | 'ellipse' | 'rect' | 'pen',
//     color: '#rrggbb', width,            Strichstärke
//     a: {x, y}, b: {x, y},               Anfang und Ende (Pfeil), sonst zwei Ecken
//     points: [{x, y}, …],                nur beim Freihandstrich
//     halo: true }                        dunkler Saum, damit die Markierung auf jedem Grund sichtbar bleibt
//
// Gerechnet wird über eine Deckungsmaske: je Pixel der Abstand zur Linie bzw.
// zur Kante der Pfeilspitze, daraus die Deckung 0…1 (geglättete Kanten).

import { createImage, cloneImage } from './pixels.js'

/** Öffnungswinkel und Länge der Pfeilspitze (in Strichstärken) — wie beim Markieren der Auftragsbilder */
const HEAD_ANGLE = 0.45
const HEAD_LENGTH = 4.5
/** Deckkraft und Breite des dunklen Saums (Anteil der Strichstärke) */
const HALO_ALPHA = 0.45
const HALO_GROW = 0.3

/** '#rrggbb' oder '#rgb' → [r, g, b] */
export function parseColor(color) {
    const hex = String(color || '').trim().replace(/^#/, '')
    const full = hex.length === 3 ? hex.split('').map((c) => c + c).join('') : hex
    if (!/^[0-9a-f]{6}$/i.test(full)) return [0, 0, 0]
    return [parseInt(full.slice(0, 2), 16), parseInt(full.slice(2, 4), 16), parseInt(full.slice(4, 6), 16)]
}

/** Strecken und gefüllte Dreiecke der Form, im Maßstab `s` */
function geometry(op, s) {
    const pt = (p) => ({ x: p.x * s, y: p.y * s })
    const a = pt(op.a || { x: 0, y: 0 })
    const b = pt(op.b || op.a || { x: 0, y: 0 })
    const width = Math.max(1, (op.width || 1) * s)
    const segments = []
    const triangles = []

    if (op.shape === 'pen') {
        const points = (op.points || []).map(pt)
        if (points.length === 1) segments.push([points[0], points[0]])
        for (let i = 1; i < points.length; i++) segments.push([points[i - 1], points[i]])
    } else if (op.shape === 'rect') {
        const x0 = Math.min(a.x, b.x)
        const x1 = Math.max(a.x, b.x)
        const y0 = Math.min(a.y, b.y)
        const y1 = Math.max(a.y, b.y)
        const corners = [{ x: x0, y: y0 }, { x: x1, y: y0 }, { x: x1, y: y1 }, { x: x0, y: y1 }]
        for (let i = 0; i < 4; i++) segments.push([corners[i], corners[(i + 1) % 4]])
    } else if (op.shape === 'ellipse') {
        const cx = (a.x + b.x) / 2
        const cy = (a.y + b.y) / 2
        const rx = Math.abs(b.x - a.x) / 2
        const ry = Math.abs(b.y - a.y) / 2
        // Vieleck mit so vielen Ecken, dass die Kanten kürzer als etwa drei Pixel sind
        const count = Math.max(24, Math.min(720, Math.ceil(Math.PI * (rx + ry) / 3)))
        let prev = { x: cx + rx, y: cy }
        for (let i = 1; i <= count; i++) {
            const angle = (i / count) * Math.PI * 2
            const next = { x: cx + Math.cos(angle) * rx, y: cy + Math.sin(angle) * ry }
            segments.push([prev, next])
            prev = next
        }
    } else {
        // Pfeil: Schaft bis kurz vor die Spitze, damit die Spitze spitz bleibt
        const angle = Math.atan2(b.y - a.y, b.x - a.x)
        const head = width * HEAD_LENGTH
        const neck = { x: b.x - Math.cos(angle) * head * 0.8, y: b.y - Math.sin(angle) * head * 0.8 }
        // Ist der Pfeil kürzer als seine Spitze, bleibt nur die Spitze
        if (Math.hypot(b.x - a.x, b.y - a.y) > head * 0.8) segments.push([a, neck])
        triangles.push([
            b,
            { x: b.x - Math.cos(angle - HEAD_ANGLE) * head, y: b.y - Math.sin(angle - HEAD_ANGLE) * head },
            { x: b.x - Math.cos(angle + HEAD_ANGLE) * head, y: b.y - Math.sin(angle + HEAD_ANGLE) * head },
        ])
    }
    return { segments, triangles, width }
}

/** Deckung einer Strecke mit runden Enden in die Maske eintragen (Höchstwert je Pixel) */
function maskSegment(mask, mw, mh, ox, oy, p, q, radius) {
    const pad = radius + 1
    const x0 = Math.max(0, Math.floor(Math.min(p.x, q.x) - pad - ox))
    const x1 = Math.min(mw - 1, Math.ceil(Math.max(p.x, q.x) + pad - ox))
    const y0 = Math.max(0, Math.floor(Math.min(p.y, q.y) - pad - oy))
    const y1 = Math.min(mh - 1, Math.ceil(Math.max(p.y, q.y) + pad - oy))
    const dx = q.x - p.x
    const dy = q.y - p.y
    const len2 = dx * dx + dy * dy
    for (let y = y0; y <= y1; y++) {
        const py = y + oy + 0.5 - p.y
        for (let x = x0; x <= x1; x++) {
            const px = x + ox + 0.5 - p.x
            let t = len2 ? (px * dx + py * dy) / len2 : 0
            t = t < 0 ? 0 : t > 1 ? 1 : t
            const ex = px - t * dx
            const ey = py - t * dy
            const cover = radius + 0.5 - Math.sqrt(ex * ex + ey * ey)
            if (cover <= 0) continue
            const i = y * mw + x
            const value = cover > 1 ? 1 : cover
            if (value > mask[i]) mask[i] = value
        }
    }
}

/** Deckung eines gefüllten Dreiecks (um `grow` Pixel vergrößert) in die Maske eintragen */
function maskTriangle(mask, mw, mh, ox, oy, tri, grow) {
    const pad = grow + 1
    const xs = tri.map((p) => p.x)
    const ys = tri.map((p) => p.y)
    const x0 = Math.max(0, Math.floor(Math.min(...xs) - pad - ox))
    const x1 = Math.min(mw - 1, Math.ceil(Math.max(...xs) + pad - ox))
    const y0 = Math.max(0, Math.floor(Math.min(...ys) - pad - oy))
    const y1 = Math.min(mh - 1, Math.ceil(Math.max(...ys) + pad - oy))
    // Kanten mit nach innen zeigender Normale (Umlaufsinn egal)
    const area = (tri[1].x - tri[0].x) * (tri[2].y - tri[0].y) - (tri[1].y - tri[0].y) * (tri[2].x - tri[0].x)
    if (!area) return
    const sign = area > 0 ? 1 : -1
    const edges = [0, 1, 2].map((i) => {
        const p = tri[i]
        const q = tri[(i + 1) % 3]
        const ex = q.x - p.x
        const ey = q.y - p.y
        const length = Math.hypot(ex, ey) || 1
        return { px: p.x, py: p.y, nx: (-ey / length) * sign, ny: (ex / length) * sign }
    })
    for (let y = y0; y <= y1; y++) {
        const cy = y + oy + 0.5
        for (let x = x0; x <= x1; x++) {
            const cx = x + ox + 0.5
            let inside = Infinity
            for (const e of edges) {
                const d = (cx - e.px) * e.nx + (cy - e.py) * e.ny
                if (d < inside) inside = d
            }
            const cover = inside + grow + 0.5
            if (cover <= 0) continue
            const i = y * mw + x
            const value = cover > 1 ? 1 : cover
            if (value > mask[i]) mask[i] = value
        }
    }
}

/** Maske in Farbe über die Ebene legen („über“, nicht vormultipliziert) */
function paintMask(layer, mask, rgb, alpha) {
    const d = layer.data
    for (let i = 0; i < mask.length; i++) {
        const sa = mask[i] * alpha
        if (sa <= 0) continue
        const k = i * 4
        const da = d[k + 3] / 255
        const out = sa + da * (1 - sa)
        d[k] = (rgb[0] * sa + d[k] * da * (1 - sa)) / out
        d[k + 1] = (rgb[1] * sa + d[k + 1] * da * (1 - sa)) / out
        d[k + 2] = (rgb[2] * sa + d[k + 2] * da * (1 - sa)) / out
        d[k + 3] = out * 255
    }
}

/**
 * Form als durchsichtige Ebene rechnen (nur der Ausschnitt, den sie bedeckt)
 *
 * @param {object} op Zeichnung (siehe Kopf der Datei)
 * @param {number} [scale] Maßstab gegenüber der vollen Auflösung
 * @param {{width:number,height:number}} [bounds] Bildgröße im selben Maßstab; außerhalb wird abgeschnitten
 * @returns {{x:number,y:number,layer:{width:number,height:number,data:Uint8ClampedArray}}|null} null = nichts zu sehen
 */
export function rasterizeShape(op, scale = 1, bounds = null) {
    const { segments, triangles, width } = geometry(op, scale)
    if (!segments.length && !triangles.length) return null
    const radius = width / 2
    const grow = op.halo === false ? 0 : Math.max(1, width * HALO_GROW)

    let minX = Infinity
    let minY = Infinity
    let maxX = -Infinity
    let maxY = -Infinity
    for (const p of [...segments.flat(), ...triangles.flat()]) {
        if (p.x < minX) minX = p.x
        if (p.x > maxX) maxX = p.x
        if (p.y < minY) minY = p.y
        if (p.y > maxY) maxY = p.y
    }
    if (!Number.isFinite(minX + minY + maxX + maxY)) return null
    const pad = radius + grow + 2
    let x0 = Math.floor(minX - pad)
    let y0 = Math.floor(minY - pad)
    let x1 = Math.ceil(maxX + pad)
    let y1 = Math.ceil(maxY + pad)
    if (bounds) {
        x0 = Math.max(0, x0)
        y0 = Math.max(0, y0)
        x1 = Math.min(bounds.width, x1)
        y1 = Math.min(bounds.height, y1)
    }
    const mw = x1 - x0
    const mh = y1 - y0
    if (mw <= 0 || mh <= 0) return null

    const layer = createImage(mw, mh)
    const build = (extra) => {
        const mask = new Float32Array(mw * mh)
        for (const [p, q] of segments) maskSegment(mask, mw, mh, x0, y0, p, q, radius + extra)
        for (const tri of triangles) maskTriangle(mask, mw, mh, x0, y0, tri, extra)
        return mask
    }
    if (grow) paintMask(layer, build(grow), [0, 0, 0], HALO_ALPHA)
    paintMask(layer, build(0), parseColor(op.color), 1)
    return { x: x0, y: y0, layer }
}

/** Ebene an der Stelle (x, y) über das Bild legen — verändert `img` */
function blendInto(img, layer, x, y) {
    const d = img.data
    const s = layer.data
    for (let row = 0; row < layer.height; row++) {
        const ty = y + row
        if (ty < 0 || ty >= img.height) continue
        for (let col = 0; col < layer.width; col++) {
            const tx = x + col
            if (tx < 0 || tx >= img.width) continue
            const si = (row * layer.width + col) * 4
            const sa = s[si + 3] / 255
            if (sa <= 0) continue
            const di = (ty * img.width + tx) * 4
            const da = d[di + 3] / 255
            const out = sa + da * (1 - sa)
            d[di] = (s[si] * sa + d[di] * da * (1 - sa)) / out
            d[di + 1] = (s[si + 1] * sa + d[di + 1] * da * (1 - sa)) / out
            d[di + 2] = (s[si + 2] * sa + d[di + 2] * da * (1 - sa)) / out
            d[di + 3] = out * 255
        }
    }
    return img
}

/**
 * Form direkt in das Bild zeichnen — verändert `img`. Nur für Zwischenbilder,
 * die sonst niemand mehr braucht (siehe applyOps).
 */
export function drawShapeInto(img, op, scale = 1) {
    const r = rasterizeShape(op, scale, img)
    return r ? blendInto(img, r.layer, r.x, r.y) : img
}

/** Form auf eine Kopie des Bilds zeichnen (das Eingabebild bleibt unverändert) */
export function drawShape(img, op, scale = 1) {
    const r = rasterizeShape(op, scale, img)
    return r ? blendInto(cloneImage(img), r.layer, r.x, r.y) : img
}

/**
 * Ist das mehr als ein bloßer Tipp? (Ein Klick ohne Bewegung ist keine Markierung.)
 */
export function shapeIsVisible(op) {
    const width = Math.max(1, op.width || 1)
    if (op.shape === 'pen') {
        const points = op.points || []
        let length = 0
        for (let i = 1; i < points.length; i++) length += Math.hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
        return length > width
    }
    return Math.hypot(op.b.x - op.a.x, op.b.y - op.a.y) > width * 2
}
