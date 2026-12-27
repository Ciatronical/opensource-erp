// src/core/lib/office/xml.js
//
// XML lesen und schreiben für die Office-Formate. Bewusst dieselbe Bibliothek
// im Browser und in den Tests (@xmldom/xmldom): so prüfen die Tests genau den
// Code, der später beim Benutzer läuft.

import { DOMParser, XMLSerializer } from '@xmldom/xmldom'

/** Namensräume der Office-Formate */
export const NS = {
    // Office Open XML (DOCX, XLSX, PPTX)
    w: 'http://schemas.openxmlformats.org/wordprocessingml/2006/main',
    r: 'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
    a: 'http://schemas.openxmlformats.org/drawingml/2006/main',
    p: 'http://schemas.openxmlformats.org/presentationml/2006/main',
    s: 'http://schemas.openxmlformats.org/spreadsheetml/2006/main',
    wp: 'http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing',
    pic: 'http://schemas.openxmlformats.org/drawingml/2006/picture',
    m: 'http://schemas.openxmlformats.org/officeDocument/2006/math',
    mc: 'http://schemas.openxmlformats.org/markup-compatibility/2006',
    v: 'urn:schemas-microsoft-com:vml',
    rel: 'http://schemas.openxmlformats.org/package/2006/relationships',
    ct: 'http://schemas.openxmlformats.org/package/2006/content-types',
    // OpenDocument (ODT, ODS, ODP)
    office: 'urn:oasis:names:tc:opendocument:xmlns:office:1.0',
    text: 'urn:oasis:names:tc:opendocument:xmlns:text:1.0',
    table: 'urn:oasis:names:tc:opendocument:xmlns:table:1.0',
    draw: 'urn:oasis:names:tc:opendocument:xmlns:drawing:1.0',
    style: 'urn:oasis:names:tc:opendocument:xmlns:style:1.0',
    fo: 'urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0',
    svg: 'urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0',
    xlink: 'http://www.w3.org/1999/xlink',
    presentation: 'urn:oasis:names:tc:opendocument:xmlns:presentation:1.0',
    number: 'urn:oasis:names:tc:opendocument:xmlns:datastyle:1.0',
    calcext: 'urn:org:documentfoundation:names:experimental:calc:xmlns:calcext:1.0',
    loext: 'urn:org:documentfoundation:names:experimental:office:xmlns:loext:1.0',
    manifest: 'urn:oasis:names:tc:opendocument:xmlns:manifest:1.0',
    xml: 'http://www.w3.org/XML/1998/namespace',
}

/** XML-Text in ein Dokument verwandeln; fehlerhaftes XML wirft */
export function parseXml(text) {
    const errors = []
    const doc = new DOMParser({
        onError: (level, message) => { if (level !== 'warning') errors.push(message) },
    }).parseFromString(text.charCodeAt(0) === 0xFEFF ? text.slice(1) : text, 'text/xml')
    if (errors.length || !doc?.documentElement) {
        throw new Error('XML nicht lesbar: ' + (errors[0] || 'kein Wurzelelement'))
    }
    return doc
}

/**
 * Dokument als XML-Text. Die XML-Deklaration der Vorlage (Kodierung,
 * standalone) bleibt erhalten — Word besteht bei manchen Teilen darauf.
 */
export function serializeXml(doc, originalText = '') {
    // Ein Wagenrücklauf im Text stammt immer aus "&#13;" (rohe werden beim Lesen
    // zu Zeilenvorschüben) und muss wieder so geschrieben werden
    let out = new XMLSerializer().serializeToString(doc).replace(/\r/g, '&#13;')
    const declaration = /^﻿?(<\?xml[^?]*\?>)(\r?\n)?/.exec(originalText)
    if (declaration && !/^<\?xml/.test(out)) out = declaration[1] + (declaration[2] || '') + out
    return out
}

/** Elementkinder (optional nur die mit Namensraum + lokalem Namen) */
export function kids(el, ns, local) {
    const out = []
    for (let node = el?.firstChild; node; node = node.nextSibling) {
        if (node.nodeType !== 1) continue
        if (ns !== undefined && (node.namespaceURI !== ns || (local && node.localName !== local))) continue
        out.push(node)
    }
    return out
}

/** Erstes Elementkind mit Namensraum + lokalem Namen (oder null) */
export function kid(el, ns, local) {
    for (let node = el?.firstChild; node; node = node.nextSibling) {
        if (node.nodeType === 1 && node.namespaceURI === ns && node.localName === local) return node
    }
    return null
}

/** Ist der Knoten ein Element mit diesem Namensraum + lokalem Namen? */
export function is(node, ns, local) {
    return !!node && node.nodeType === 1 && node.namespaceURI === ns && node.localName === local
}

/** Alle Nachfahren mit Namensraum + lokalem Namen, in Dokumentreihenfolge */
export function descendants(el, ns, local) {
    const list = el.getElementsByTagNameNS(ns, local)
    const out = []
    for (let i = 0; i < list.length; i++) out.push(list[i])
    return out
}

/** Attribut mit Namensraum (oder null, wenn es fehlt) */
export function attr(el, ns, local) {
    if (!el) return null
    return el.hasAttributeNS(ns, local) ? el.getAttributeNS(ns, local) : null
}

/** Gesamter Text eines Elements */
export function textOf(el) {
    return el?.textContent || ''
}

/** Einzelnen Knoten als XML-Text (für Vergleiche in Tests) */
export function nodeXml(node) {
    return new XMLSerializer().serializeToString(node)
}

/** Alle Kinder eines Elements entfernen */
export function clear(el) {
    while (el.firstChild) el.removeChild(el.firstChild)
}

/** Knoten hinter einem anderen einfügen */
export function insertAfter(node, ref) {
    ref.parentNode.insertBefore(node, ref.nextSibling)
}
