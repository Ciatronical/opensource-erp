// src/core/lib/pdf/write.js
//
// Operationen in die PDF schreiben (pdf-lib, läuft im Browser und unter Node).
//
// Markierungen kommen als Vektorgrafik beziehungsweise Text in einen eigenen
// Inhaltsstrom am Ende der Seite — die Seite wird nicht gerastert, vorhandener
// Inhalt, Schriften, Bilder, Formularfelder, Lesezeichen und Metadaten bleiben
// unangetastet. Der bestehende Inhalt der Seite wird in q … Q geklammert, damit
// seine Grafikzustände (Transformationen, Farben) die Markierung nicht verschieben.
//
// Ohne wirksame Operation kommen die Originalbytes unverändert zurück.

import {
    PDFDocument, PDFName, PDFRef, PDFDict, PDFArray, PDFStream, StandardFonts, degrees, rgb,
    pushGraphicsState, popGraphicsState, concatTransformationMatrix, setLineWidth, setLineCap, setLineJoin,
    setStrokingColor, setFillingColor, moveTo, lineTo, appendBezierCurve, closePath, stroke, fill, LineCapStyle, LineJoinStyle,
} from 'pdf-lib'
import { loadDocument, pageInfo, PdfError } from './inspect.js'
import { buildModel } from './session.js'
import { sanitizeText } from './text.js'
import { arrowParts, ellipseCurves, normRect, normRotation, textLayout, textUserAngle, viewToUser, viewToUserMatrix } from './geometry.js'
import { editWarnings } from './warnings.js'

/** '#rrggbb' oder '#rgb' → pdf-lib-Farbe */
export function colorOf(color) {
    const hex = String(color || '').trim().replace(/^#/, '')
    const full = hex.length === 3 ? hex.split('').map((c) => c + c).join('') : hex
    if (!/^[0-9a-f]{6}$/i.test(full)) return rgb(0, 0, 0)
    return rgb(parseInt(full.slice(0, 2), 16) / 255, parseInt(full.slice(2, 4), 16) / 255, parseInt(full.slice(4, 6), 16) / 255)
}

/** Operatoren einer Form (Koordinaten der Ausgangsansicht; die Matrix davor rechnet in den Benutzerraum um) */
function drawOperators(op) {
    const color = colorOf(op.color)
    const a = op.a || { x: 0, y: 0 }
    const b = op.b || a
    const width = Math.max(0.1, op.width || 1)
    const ops = [pushGraphicsState(), setStrokingColor(color), setFillingColor(color), setLineWidth(width), setLineCap(LineCapStyle.Round), setLineJoin(LineJoinStyle.Round)]
    if (op.type === 'cover') {
        const r = normRect(a, b)
        ops.push(moveTo(r.x, r.y), lineTo(r.x + r.width, r.y), lineTo(r.x + r.width, r.y + r.height), lineTo(r.x, r.y + r.height), closePath(), fill())
    } else if (op.shape === 'pen') {
        const pts = op.points && op.points.length ? op.points : [a]
        ops.push(moveTo(pts[0].x, pts[0].y))
        // Ein einzelner Punkt wird als kurzer Strich gezeichnet, damit er sichtbar bleibt (runde Enden)
        if (pts.length === 1) ops.push(lineTo(pts[0].x, pts[0].y))
        for (let i = 1; i < pts.length; i++) ops.push(lineTo(pts[i].x, pts[i].y))
        ops.push(stroke())
    } else if (op.shape === 'rect') {
        const r = normRect(a, b)
        ops.push(moveTo(r.x, r.y), lineTo(r.x + r.width, r.y), lineTo(r.x + r.width, r.y + r.height), lineTo(r.x, r.y + r.height), closePath(), stroke())
    } else if (op.shape === 'ellipse') {
        const e = ellipseCurves(a, b)
        ops.push(moveTo(e.start.x, e.start.y))
        for (const [c1, c2, p] of e.curves) ops.push(appendBezierCurve(c1.x, c1.y, c2.x, c2.y, p.x, p.y))
        ops.push(closePath(), stroke())
    } else {
        // Pfeil: Schaft als Strich, Spitze als gefülltes Dreieck
        const { shaft, head } = arrowParts(a, b, width)
        if (shaft) ops.push(moveTo(shaft[0].x, shaft[0].y), lineTo(shaft[1].x, shaft[1].y), stroke())
        ops.push(moveTo(head[0].x, head[0].y), lineTo(head[1].x, head[1].y), lineTo(head[2].x, head[2].y), closePath(), fill())
    }
    ops.push(popGraphicsState())
    return ops
}

/** Alle von den Wurzelobjekten aus erreichbaren Objekte behalten, den Rest verwerfen (gelöschte Seiten) */
function pruneUnreachable(doc) {
    const ctx = doc.context
    const reached = new Set()
    const stack = []
    const push = (obj) => { if (obj) stack.push(obj) }
    const info = ctx.trailerInfo
    for (const key of ['Root', 'Info', 'Encrypt', 'ID']) push(info[key])
    while (stack.length) {
        const obj = stack.pop()
        if (obj instanceof PDFRef) {
            if (reached.has(obj)) continue
            reached.add(obj)
            push(ctx.lookup(obj))
        } else if (obj instanceof PDFDict) {
            for (const v of obj.values()) push(v)
        } else if (obj instanceof PDFArray) {
            for (const v of obj.asArray()) push(v)
        } else if (obj instanceof PDFStream) {
            push(obj.dict)
        }
    }
    let removed = 0
    for (const [ref] of ctx.enumerateIndirectObjects()) {
        if (!reached.has(ref)) { ctx.delete(ref); removed++ }
    }
    return removed
}

/** Von der Seitenwurzel geerbte Einträge an die Seite schreiben, bevor sie in einen anderen Knoten wandert */
function materializeInherited(page) {
    const leaf = page.node
    for (const key of ['MediaBox', 'CropBox', 'Rotate', 'Resources']) {
        const name = PDFName.of(key)
        if (leaf.has(name)) continue
        const inherited = leaf.getInheritableAttribute(name)
        if (inherited) leaf.set(name, inherited)
    }
}

/**
 * Operationen auf die PDF anwenden.
 *
 * @param {Uint8Array} bytes Original
 * @param {object[]} ops gültige Operationen (siehe session.js)
 * @param {{ doc?: import('pdf-lib').PDFDocument }} [options] bereits geladenes Dokument (wird verändert!)
 * @returns {Promise<{ bytes: Uint8Array, changed: boolean, pages: number, warnings: Array<{code:string,count:number}> }>}
 * @throws {PdfError} encrypted | invalid
 */
export async function applyOps(bytes, ops, options = {}) {
    const doc = options.doc || (await loadDocument(bytes))
    const model = buildModel(doc.getPageCount(), ops)
    if (model.identity) return { bytes, changed: false, pages: doc.getPageCount(), warnings: [] }

    const pages = doc.getPages()
    const infos = pages.map(pageInfo)
    let font = null

    // 1. Markierungen auf die Originalseiten zeichnen
    for (const entry of model.pages) {
        if (!entry.marks.length) continue
        const page = pages[entry.orig]
        const info = infos[entry.orig]
        page.node.normalize()
        // bestehenden Inhalt klammern, dann den eigenen Strom anhängen
        const start = doc.context.register(doc.context.contentStream([pushGraphicsState()]))
        const end = doc.context.register(doc.context.contentStream([popGraphicsState()]))
        page.node.wrapContentStreams(start, end)
        page.getContentStream()
        const matrix = viewToUserMatrix(info)
        for (const mark of entry.marks) {
            if (mark.type === 'text') {
                font = font || (await doc.embedFont(StandardFonts.Helvetica))
                const layout = textLayout({ ...mark, text: sanitizeText(mark.text).text })
                const angle = textUserAngle(mark, info)
                for (const line of layout.lines) {
                    if (!line.text) continue
                    const p = viewToUser(line, info)
                    page.drawText(line.text, { x: p.x, y: p.y, size: mark.size || 12, font, color: colorOf(mark.color), rotate: degrees(angle) })
                }
            } else {
                page.pushOperators(pushGraphicsState(), concatTransformationMatrix(...matrix), ...drawOperators(mark), popGraphicsState())
            }
        }
    }

    // 2. Drehen
    for (const entry of model.pages) {
        if (!entry.rotate) continue
        const page = pages[entry.orig]
        page.setRotation(degrees(normRotation(infos[entry.orig].rotate + entry.rotate)))
    }

    // 3. Gelöschte Seiten entfernen und Reihenfolge herstellen
    const order = model.pages.map((p) => p.orig)
    // Auch das Löschen am Ende zählt: dann stimmt jede verbliebene Seite mit ihrer Stelle überein, es fehlen aber welche
    const reordered = order.length !== pages.length || order.some((orig, i) => orig !== i)
    if (reordered) {
        for (const page of pages) materializeInherited(page)
        // gelöschte Seiten leeren, damit ihr Inhalt nicht in der Datei zurückbleibt (auch wenn ein Lesezeichen noch auf sie zeigt)
        for (const orig of model.deleted) {
            const leaf = pages[orig].node
            for (const key of ['Contents', 'Annots', 'Thumb', 'Resources']) leaf.delete(PDFName.of(key))
        }
        for (let i = pages.length - 1; i >= 0; i--) doc.removePage(i)
        for (const orig of order) doc.addPage(pages[orig])
        if (model.deleted.length) pruneUnreachable(doc)
    }

    const out = await doc.save({ updateFieldAppearances: false, addDefaultPage: false })
    return { bytes: out, changed: true, pages: order.length, warnings: editWarnings(model) }
}

export { PdfError }
