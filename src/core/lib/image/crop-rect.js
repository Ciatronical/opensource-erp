// src/core/lib/image/crop-rect.js
//
// Rechnen mit dem Auswahlrahmen beim Zuschneiden (reine Funktionen, ohne DOM):
// Seitenverhältnis, Verschieben, Ziehen an den Griffen. Rechtecke sind
// { x, y, w, h } in Bildpixeln (Kommazahlen erlaubt, gerundet wird erst beim
// Anwenden). W und H sind die Maße des Bilds.

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v))

/**
 * Größtes mittiges Rechteck mit diesem Seitenverhältnis
 *
 * @param {number} ratio Breite / Höhe
 */
export function fitRatio(W, H, ratio) {
    let w = W
    let h = W / ratio
    if (h > H) {
        h = H
        w = H * ratio
    }
    return { x: (W - w) / 2, y: (H - h) / 2, w, h }
}

/** Rahmen verschieben, bleibt im Bild */
export function moveRect(r, dx, dy, W, H) {
    return { x: clamp(r.x + dx, 0, W - r.w), y: clamp(r.y + dy, 0, H - r.h), w: r.w, h: r.h }
}

/**
 * Rahmen an einem Griff ziehen
 *
 * @param {{x:number,y:number,w:number,h:number}} r Ausgangsrahmen beim Anfassen
 * @param {'n'|'s'|'e'|'w'|'ne'|'nw'|'se'|'sw'} handle
 * @param {number} dx Verschiebung seit dem Anfassen in Bildpixeln
 * @param {number} dy
 * @param {number} [ratio] feste Breite/Höhe oder null für frei
 * @param {number} [min] kleinste Kantenlänge
 */
export function resizeRect(r, handle, dx, dy, W, H, ratio = null, min = 1) {
    const west = handle.includes('w')
    const east = handle.includes('e')
    const north = handle.includes('n')
    const south = handle.includes('s')
    const x2 = r.x + r.w
    const y2 = r.y + r.h

    if (!ratio) {
        let nx = r.x
        let nx2 = x2
        let ny = r.y
        let ny2 = y2
        if (west) nx = clamp(r.x + dx, 0, x2 - min)
        if (east) nx2 = clamp(x2 + dx, r.x + min, W)
        if (north) ny = clamp(r.y + dy, 0, y2 - min)
        if (south) ny2 = clamp(y2 + dy, r.y + min, H)
        return { x: nx, y: ny, w: nx2 - nx, h: ny2 - ny }
    }

    // Mindestgröße gilt für die kürzere Kante
    const minW = min * Math.max(1, ratio)
    const minH = min * Math.max(1, 1 / ratio)

    if ((west || east) && (north || south)) {
        // Ecke: gegenüberliegende Ecke bleibt stehen
        const ax = west ? x2 : r.x
        const ay = north ? y2 : r.y
        const sx = west ? -1 : 1
        const sy = north ? -1 : 1
        const px = (west ? r.x : x2) + dx
        const py = (north ? r.y : y2) + dy
        let w = Math.max(minW, sx * (px - ax))
        const h0 = Math.max(minH, sy * (py - ay))
        w = Math.max(w, h0 * ratio)
        w = Math.min(w, sx > 0 ? W - ax : ax, (sy > 0 ? H - ay : ay) * ratio)
        w = Math.max(w, minW)
        const h = w / ratio
        return { x: sx > 0 ? ax : ax - w, y: sy > 0 ? ay : ay - h, w, h }
    }

    if (west || east) {
        // Seitengriff: Breite folgt dem Zeiger, Höhe mittig dazu
        const cy = r.y + r.h / 2
        const maxH = 2 * Math.min(cy, H - cy)
        let w = Math.max(minW, west ? x2 - (r.x + dx) : r.w + dx)
        w = Math.min(w, west ? x2 : W - r.x, maxH * ratio)
        const h = w / ratio
        return { x: west ? x2 - w : r.x, y: cy - h / 2, w, h }
    }

    const cx = r.x + r.w / 2
    const maxW = 2 * Math.min(cx, W - cx)
    let h = Math.max(minH, north ? y2 - (r.y + dy) : r.h + dy)
    h = Math.min(h, north ? y2 : H - r.y, maxW / ratio)
    const w = h * ratio
    return { x: cx - w / 2, y: north ? y2 - h : r.y, w, h }
}
