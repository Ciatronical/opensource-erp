// src/core/lib/pdf/inspect.js
//
// PDF öffnen und prüfen: Seiten (sichtbare Fläche, Drehung), Verschlüsselung,
// Signatur, Formulare, PDF/A. Reine Logik mit pdf-lib, läuft im Browser und
// unter Node (kein DOM, keine Node-Module).
//
// Fehlercodes (PdfError.code):
//   encrypted  die Datei ist verschlüsselt/kennwortgeschützt — wird nicht bearbeitet
//   invalid    die Datei ist keine lesbare PDF
//
// Warnhinweise (Feld `warnings` von inspectPdf, Form { code, count? }):
//   signed     digital signiert — Speichern macht die Signatur ungültig
//   forms      Formularfelder (AcroForm) bleiben erhalten, sind hier aber nicht ausfüllbar
//   xfa        XFA-Formular — wird nicht unterstützt und kann beim Speichern seine Funktion verlieren
//   pdfa       die Datei weist sich als PDF/A aus — Speichern kann die Konformität zerstören

import { PDFDocument, PDFName, PDFDict, PDFArray, PDFNumber, PDFRawStream, PDFStream, ParseSpeeds, decodePDFRawStream } from 'pdf-lib'
import { normRotation } from './geometry.js'

export class PdfError extends Error {
    constructor(code, detail) {
        super(detail ? `${code}: ${detail}` : code)
        this.name = 'PdfError'
        this.code = code
        this.detail = detail || ''
    }
}

const N = (name) => PDFName.of(name)
const FALLBACK_BOX = { x: 0, y: 0, width: 612, height: 792 }

/**
 * PDF mit pdf-lib laden. Wirft PdfError('encrypted' | 'invalid').
 *
 * @param {Uint8Array} bytes
 * @returns {Promise<PDFDocument>}
 */
export async function loadDocument(bytes) {
    // Kopf prüfen: das Dokument beginnt mit %PDF- (nach höchstens 1 KiB Vorspann)
    const head = bytes.subarray(0, 1024)
    let found = false
    for (let i = 0; i + 4 < head.length; i++) {
        if (head[i] === 0x25 && head[i + 1] === 0x50 && head[i + 2] === 0x44 && head[i + 3] === 0x46 && head[i + 4] === 0x2d) { found = true; break }
    }
    if (!found) throw new PdfError('invalid', 'kein PDF-Kopf')
    let doc
    try {
        doc = await PDFDocument.load(bytes, { ignoreEncryption: true, updateMetadata: false, parseSpeed: ParseSpeeds.Fast })
    } catch (e) {
        throw new PdfError('invalid', e && e.message)
    }
    if (doc.isEncrypted) throw new PdfError('encrypted')
    let count = 0
    try {
        count = doc.getPageCount()
    } catch (e) {
        throw new PdfError('invalid', e && e.message)
    }
    if (count < 1) throw new PdfError('invalid', 'keine Seiten')
    return doc
}

/** [llx, lly, urx, ury] → { x, y, width, height } (Ecken beliebig angeordnet) */
function boxOf(array) {
    if (!(array instanceof PDFArray) || array.size() < 4) return null
    const v = []
    for (let i = 0; i < 4; i++) {
        const n = array.lookupMaybe(i, PDFNumber)
        if (!n) return null
        v.push(n.asNumber())
    }
    const x = Math.min(v[0], v[2])
    const y = Math.min(v[1], v[3])
    return { x, y, width: Math.abs(v[2] - v[0]), height: Math.abs(v[3] - v[1]) }
}

function intersect(a, b) {
    const x0 = Math.max(a.x, b.x)
    const y0 = Math.max(a.y, b.y)
    const x1 = Math.min(a.x + a.width, b.x + b.width)
    const y1 = Math.min(a.y + a.height, b.y + b.height)
    return x1 > x0 && y1 > y0 ? { x: x0, y: y0, width: x1 - x0, height: y1 - y0 } : null
}

/**
 * Sichtbare Fläche und Drehung einer Seite — so, wie sie auch pdf.js anzeigt:
 * CropBox geschnitten mit MediaBox (ohne CropBox: MediaBox), /Rotate geerbt.
 *
 * @param {import('pdf-lib').PDFPage} page
 * @returns {{ box: {x:number,y:number,width:number,height:number}, rotate: number }}
 */
export function pageInfo(page) {
    const leaf = page.node
    const media = boxOf(leaf.MediaBox()) || FALLBACK_BOX
    const crop = boxOf(leaf.CropBox())
    const box = (crop && intersect(crop, media)) || (media.width > 0 && media.height > 0 ? media : FALLBACK_BOX)
    return { box, rotate: normRotation(page.getRotation().angle) }
}

/** Alle Seiten eines geladenen Dokuments */
export function pageInfos(doc) {
    return doc.getPages().map(pageInfo)
}

/** Felder des Formulars (rekursiv über Kids) — liefert Anzahl der Ausfüllfelder und ob ein signiertes Feld dabei ist */
function walkFields(fields) {
    let count = 0
    let signed = false
    const seen = new Set()
    const visit = (field, inheritedType) => {
        if (!(field instanceof PDFDict) || seen.has(field)) return
        seen.add(field)
        const type = field.lookup(N('FT')) || inheritedType
        const kids = field.lookupMaybe(N('Kids'), PDFArray)
        // Kinder mit /T oder eigenen /Kids sind Felder; reine Widget-Kinder gehören zum Feld selbst
        const kidFields = []
        if (kids) {
            for (let i = 0; i < kids.size(); i++) {
                const kid = kids.lookupMaybe(i, PDFDict)
                if (kid && (kid.has(N('T')) || kid.has(N('Kids')))) kidFields.push(kid)
            }
        }
        if (kidFields.length) {
            for (const kid of kidFields) visit(kid, type)
            return
        }
        // Signaturfelder zählen nicht als auszufüllendes Formular
        if (type === N('Sig')) {
            if (field.has(N('V'))) signed = true
            return
        }
        count++
    }
    for (let i = 0; i < fields.size(); i++) visit(fields.lookupMaybe(i, PDFDict), undefined)
    return { count, signed }
}

/** XMP-Metadaten als Text (leer, wenn es keine gibt oder sie sich nicht lesen lassen) */
function xmpText(doc) {
    try {
        const stream = doc.catalog.lookupMaybe(N('Metadata'), PDFStream)
        if (!stream) return ''
        const raw = stream instanceof PDFRawStream && stream.dict.has(N('Filter')) ? decodePDFRawStream(stream).decode() : stream.getContents()
        let text = ''
        for (let i = 0; i < raw.length; i += 8192) text += String.fromCharCode.apply(null, raw.subarray(i, i + 8192))
        return text
    } catch {
        return ''
    }
}

/**
 * Eigenschaften des Dokuments, die beim Speichern zu Warnungen führen.
 *
 * @param {PDFDocument} doc
 * @returns {{ signed: boolean, forms: boolean, formFields: number, xfa: boolean, pdfa: boolean }}
 */
export function inspectDocument(doc) {
    let signed = false
    let forms = false
    let formFields = 0
    let xfa = false
    const acro = doc.catalog.lookupMaybe(N('AcroForm'), PDFDict)
    if (acro) {
        xfa = acro.has(N('XFA'))
        const fields = acro.lookupMaybe(N('Fields'), PDFArray)
        if (fields) {
            const r = walkFields(fields)
            formFields = r.count
            forms = r.count > 0
            signed = r.signed
        }
    }
    // Zertifizierte Dokumente (Änderungsrechte) tragen /Perms mit DocMDP
    const perms = doc.catalog.lookupMaybe(N('Perms'), PDFDict)
    if (perms && perms.has(N('DocMDP'))) signed = true
    const pdfa = /pdfaid:part/.test(xmpText(doc))
    return { signed, forms, formFields, xfa, pdfa }
}

/**
 * PDF öffnen und prüfen.
 *
 * @param {Uint8Array} bytes
 * @returns {Promise<{ doc: PDFDocument, pageCount: number, pages: Array<{box:object,rotate:number}>,
 *   signed: boolean, forms: boolean, xfa: boolean, pdfa: boolean, warnings: Array<{code:string,count?:number}> }>}
 * @throws {PdfError} encrypted | invalid
 */
export async function inspectPdf(bytes) {
    const doc = await loadDocument(bytes)
    const flags = inspectDocument(doc)
    const warnings = []
    if (flags.signed) warnings.push({ code: 'signed' })
    if (flags.xfa) warnings.push({ code: 'xfa' })
    else if (flags.forms) warnings.push({ code: 'forms', count: flags.formFields })
    if (flags.pdfa) warnings.push({ code: 'pdfa' })
    const pages = pageInfos(doc)
    return { doc, pageCount: pages.length, pages, ...flags, warnings }
}
