// src/core/lib/pdf/geometry.js
//
// Koordinaten des PDF-Editors — reine Rechnung ohne DOM und ohne pdf-lib.
//
// Drei Koordinatensysteme (alle in PDF-Punkten, 1 pt = 1/72 Zoll):
//
//   Benutzerraum  Ursprung unten links, y nach oben, wie im PDF selbst.
//                 Die sichtbare Fläche ist CropBox ∩ MediaBox und kann einen
//                 Versatz haben (box.x / box.y).
//   Ausgangsansicht  So zeigt ein Betrachter die Seite mit ihrem eigenen /Rotate:
//                 Ursprung oben links, y nach unten. Alle Markierungen werden in
//                 dieser Ansicht abgelegt — so bleiben sie an der Seite haften,
//                 wenn der Benutzer die Seite später dreht.
//   Anzeige       Ausgangsansicht, zusätzlich um `extra` (0/90/180/270, im
//                 Uhrzeigersinn) gedreht, die der Benutzer im Editor eingestellt hat.
//
// Eine Seite wird beschrieben durch `info = { box: {x, y, width, height}, rotate }`
// (box = sichtbare Fläche im Benutzerraum, rotate = /Rotate der Seite, 0/90/180/270).

/** Öffnungswinkel und Länge der Pfeilspitze (in Strichstärken) — wie im Bildeditor (lib/image/draw.js) */
export const HEAD_ANGLE = 0.45
export const HEAD_LENGTH = 4.5
/** Zeilenhöhe und Grundlinie von Text, als Vielfaches der Schriftgröße (Vorschau und PDF rechnen gleich) */
export const TEXT_LINE_HEIGHT = 1.2
export const TEXT_BASELINE = 0.95
/** Kreisbogen als Bézierkurve: Abstand der Stützpunkte */
const KAPPA = 0.5522847498307936

/** Beliebigen Winkel auf 0/90/180/270 bringen (Vielfache von 90, sonst 0) */
export function normRotation(angle) {
    const n = Number(angle)
    if (!Number.isFinite(n)) return 0
    const r = ((Math.round(n) % 360) + 360) % 360
    return r % 90 === 0 ? r : 0
}

/** Abmessungen der Ausgangsansicht (mit /Rotate der Seite) */
export function baseSize(info) {
    const { width, height } = info.box
    return normRotation(info.rotate) % 180 === 0 ? { width, height } : { width: height, height: width }
}

/** Abmessungen der Anzeige bei zusätzlicher Drehung `extra` */
export function displaySize(base, extra) {
    return normRotation(extra) % 180 === 0 ? { width: base.width, height: base.height } : { width: base.height, height: base.width }
}

/** Punkt der Ausgangsansicht → Anzeige (Drehung `extra` im Uhrzeigersinn) */
export function baseToDisplay(p, extra, base) {
    switch (normRotation(extra)) {
        case 90: return { x: base.height - p.y, y: p.x }
        case 180: return { x: base.width - p.x, y: base.height - p.y }
        case 270: return { x: p.y, y: base.width - p.x }
        default: return { x: p.x, y: p.y }
    }
}

/** Punkt der Anzeige → Ausgangsansicht (Umkehrung von baseToDisplay) */
export function displayToBase(p, extra, base) {
    switch (normRotation(extra)) {
        case 90: return { x: p.y, y: base.height - p.x }
        case 180: return { x: base.width - p.x, y: base.height - p.y }
        case 270: return { x: base.width - p.y, y: p.x }
        default: return { x: p.x, y: p.y }
    }
}

/**
 * Abbildung Ausgangsansicht → Benutzerraum als PDF-Matrix [a, b, c, d, e, f]
 * (x' = a·x + c·y + e, y' = b·x + d·y + f). Eine reine Drehung/Spiegelung ohne
 * Streckung: Strichstärken und Winkel bleiben erhalten.
 */
export function viewToUserMatrix(info) {
    const { x: bx, y: by, width: W, height: H } = info.box
    switch (normRotation(info.rotate)) {
        case 90: return [0, 1, 1, 0, bx, by]
        case 180: return [-1, 0, 0, 1, bx + W, by]
        case 270: return [0, -1, -1, 0, bx + W, by + H]
        default: return [1, 0, 0, -1, bx, by + H]
    }
}

/** Punkt der Ausgangsansicht → Benutzerraum */
export function viewToUser(p, info) {
    const [a, b, c, d, e, f] = viewToUserMatrix(info)
    return { x: a * p.x + c * p.y + e, y: b * p.x + d * p.y + f }
}

/** Zwei Rechteckecken → Rechteck mit Ursprung links oben */
export function normRect(a, b) {
    const x = Math.min(a.x, b.x)
    const y = Math.min(a.y, b.y)
    return { x, y, width: Math.abs(b.x - a.x), height: Math.abs(b.y - a.y) }
}

/**
 * Pfeil als Schaft und Spitze (Geometrie wie lib/image/draw.js).
 *
 * @returns {{ shaft: [{x,y},{x,y}]|null, head: [{x,y},{x,y},{x,y}] }}
 */
export function arrowParts(a, b, width) {
    const angle = Math.atan2(b.y - a.y, b.x - a.x)
    const head = width * HEAD_LENGTH
    const neck = { x: b.x - Math.cos(angle) * head * 0.8, y: b.y - Math.sin(angle) * head * 0.8 }
    return {
        shaft: Math.hypot(b.x - a.x, b.y - a.y) > head * 0.8 ? [a, neck] : null,
        head: [
            b,
            { x: b.x - Math.cos(angle - HEAD_ANGLE) * head, y: b.y - Math.sin(angle - HEAD_ANGLE) * head },
            { x: b.x - Math.cos(angle + HEAD_ANGLE) * head, y: b.y - Math.sin(angle + HEAD_ANGLE) * head },
        ],
    }
}

/**
 * Ellipse in den Ecken a/b als vier Bézierkurven.
 *
 * @returns {{ start: {x,y}, curves: Array<[{x,y},{x,y},{x,y}]> }}
 */
export function ellipseCurves(a, b) {
    const cx = (a.x + b.x) / 2
    const cy = (a.y + b.y) / 2
    const rx = Math.abs(b.x - a.x) / 2
    const ry = Math.abs(b.y - a.y) / 2
    const kx = rx * KAPPA
    const ky = ry * KAPPA
    return {
        start: { x: cx + rx, y: cy },
        curves: [
            [{ x: cx + rx, y: cy + ky }, { x: cx + kx, y: cy + ry }, { x: cx, y: cy + ry }],
            [{ x: cx - kx, y: cy + ry }, { x: cx - rx, y: cy + ky }, { x: cx - rx, y: cy }],
            [{ x: cx - rx, y: cy - ky }, { x: cx - kx, y: cy - ry }, { x: cx, y: cy - ry }],
            [{ x: cx + kx, y: cy - ry }, { x: cx + rx, y: cy - ky }, { x: cx + rx, y: cy }],
        ],
    }
}

/**
 * Zeilen einer Textmarkierung: Anfangspunkt der Grundlinie je Zeile in der
 * Ausgangsansicht. `op.rot` (0/90/180/270, im Uhrzeigersinn) dreht den Text
 * samt Zeilenabstand um den Ankerpunkt (x, y = linke obere Ecke des Textes).
 *
 * @returns {{ lines: Array<{ text: string, x: number, y: number }>, rot: number }}
 */
export function textLayout(op) {
    const rot = normRotation(op.rot || 0)
    const rad = (rot * Math.PI) / 180
    // „unten“ im Text, in der y-nach-unten-Ansicht um rot im Uhrzeigersinn gedreht
    const down = { x: -Math.sin(rad), y: Math.cos(rad) }
    const size = op.size || 12
    const lines = String(op.text ?? '').split(/\r\n|\r|\n/).map((text, i) => {
        const offset = size * (TEXT_BASELINE + i * TEXT_LINE_HEIGHT)
        return { text: text.replace(/\t/g, '    '), x: op.x + down.x * offset, y: op.y + down.y * offset }
    })
    return { lines, rot }
}

/** Winkel des Textes im Benutzerraum (gegen den Uhrzeigersinn, wie pdf-lib `rotate`) */
export function textUserAngle(op, info) {
    return normRotation(normRotation(info.rotate) - normRotation(op.rot || 0))
}
