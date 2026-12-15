// src/core/lib/pdf/session.js
//
// Verlauf und Seitenmodell des PDF-Editors (reine Logik, läuft unter Node).
//
// Der Verlauf ist eine Liste von Operationen auf dem Original (Rückgängig und
// Wiederherstellen verschieben nur den Zeiger, siehe lib/image/history.js).
// Jede Operation bezieht sich auf die ORIGINALseite (`page`, 0-basiert) — so
// bleibt eine Markierung an ihrer Seite, auch wenn diese später verschoben,
// gedreht oder gelöscht wird.
//
// Operationen (Koordinaten in der Ausgangsansicht der Seite, in Punkten, siehe geometry.js):
//   { type: 'draw',  page, shape: 'arrow'|'ellipse'|'rect'|'pen', color: '#rrggbb', width,
//                    a: {x, y}, b: {x, y}, points?: [{x, y}, …] }
//   { type: 'text',  page, x, y, size, color, text, rot? }    x/y = linke obere Ecke
//   { type: 'cover', page, a: {x, y}, b: {x, y}, color }      gefülltes Rechteck
//   { type: 'rotate', page, delta: 90 | -90 }
//   { type: 'delete', page }                                  die letzte verbleibende Seite bleibt
//   { type: 'move',   page, dir: -1 | 1 }                     eine Position nach oben/unten

import { createHistory } from '../image/history.js'
import { normRotation } from './geometry.js'

const MARK_TYPES = new Set(['draw', 'text', 'cover'])

/**
 * Operationen auf eine Seitenliste anwenden.
 *
 * @param {number} pageCount Seitenzahl des Originals
 * @param {object[]} ops gültige Operationen in Reihenfolge
 * @returns {{
 *   pages: Array<{ orig: number, rotate: number, marks: object[] }>,
 *   deleted: number[], covers: number, texts: number, identity: boolean
 * }}
 *   pages = Seiten in der Reihenfolge der Ausgabe (rotate = zusätzliche Drehung 0/90/180/270,
 *   marks = Markierungen in Zeichenreihenfolge), identity = das Ergebnis gleicht dem Original
 */
export function buildModel(pageCount, ops) {
    let pages = Array.from({ length: pageCount }, (_, orig) => ({ orig, rotate: 0, marks: [] }))
    const deleted = []
    for (const op of ops) {
        const index = pages.findIndex((p) => p.orig === op.page)
        if (index < 0) continue // Seite gelöscht (oder unbekannt): Operation ohne Wirkung
        const page = pages[index]
        if (MARK_TYPES.has(op.type)) {
            page.marks.push(op)
        } else if (op.type === 'rotate') {
            page.rotate = normRotation(page.rotate + (op.delta < 0 ? -90 : 90))
        } else if (op.type === 'delete') {
            if (pages.length > 1) {
                pages = pages.filter((p) => p !== page)
                deleted.push(page.orig)
            }
        } else if (op.type === 'move') {
            const target = Math.max(0, Math.min(pages.length - 1, index + (op.dir < 0 ? -1 : 1)))
            if (target !== index) {
                pages.splice(index, 1)
                pages.splice(target, 0, page)
            }
        }
    }
    let covers = 0
    let texts = 0
    for (const p of pages) {
        for (const m of p.marks) {
            if (m.type === 'cover') covers++
            else if (m.type === 'text') texts++
        }
    }
    const identity =
        pages.length === pageCount &&
        pages.every((p, i) => p.orig === i && p.rotate === 0 && p.marks.length === 0)
    return { pages, deleted, covers, texts, identity }
}

/**
 * Bearbeitungssitzung: Verlauf + Seitenmodell.
 *
 * @param {number} pageCount Seitenzahl des Originals
 */
export function createPdfSession(pageCount) {
    const history = createHistory()
    let cache = null
    let cacheKey = ''

    function model() {
        const key = history.key()
        if (!cache || key !== cacheKey) {
            cache = buildModel(pageCount, history.ops())
            cacheKey = key
        }
        return cache
    }

    /** Operation anhängen; leere Markierungen werden nicht aufgenommen */
    function push(op) {
        if (op.type === 'text' && !String(op.text ?? '').trim()) return null
        return history.push(op)
    }

    return {
        pageCount,
        push,
        undo: () => history.undo(),
        redo: () => history.redo(),
        canUndo: () => history.canUndo(),
        canRedo: () => history.canRedo(),
        ops: () => history.ops(),
        model,
        isDirty: () => history.isDirty(),
        markSaved: () => history.markSaved(),
        /** Darf diese Seite gelöscht werden? (nicht die letzte verbleibende) */
        canDelete: () => model().pages.length > 1,
        rotatePage: (page, delta) => push({ type: 'rotate', page, delta: delta < 0 ? -90 : 90 }),
        deletePage: (page) => (model().pages.length > 1 ? push({ type: 'delete', page }) : null),
        movePage: (page, dir) => push({ type: 'move', page, dir: dir < 0 ? -1 : 1 }),
    }
}
