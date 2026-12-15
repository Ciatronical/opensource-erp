// src/core/lib/office/odp.js
//
// OpenDocument-Präsentationen (ODP) lesen und gezielt ändern. Wie bei PPTX
// wird nur das angefasste Stück von content.xml geändert; Stile, Master,
// Animationen, Diagramme und Notizen bleiben unberührt. Formatwechsel im Text
// bekommen neue automatische Stile (nie werden fremde Stile geändert).
//
// Einheiten im Modell: Punkt.

import { openPackage, OfficeError } from './package.js'
import { NS, kids, kid, descendants } from './xml.js'
import {
    SlidesDocument, applyParagraphItems, diffRange, mimeOf, FIELD_CHAR, BREAK_CHAR,
} from './slides-core.js'

const DRAW = NS.draw
const TEXT = NS.text
const STYLE = NS.style
const FO = NS.fo
const SVG = NS.svg
const PRES = NS.presentation
const XLINK = NS.xlink
const OFFICE = NS.office
const MANIFEST = NS.manifest
const PT_PER_CM = 72 / 2.54

// ── Kleine Helfer ────────────────────────────────────────────────────────

/** Länge ("2.5cm", "10pt", "1in") in Punkt; null wenn nicht lesbar */
function lengthPt(value) {
    if (value == null) return null
    const m = /^\s*(-?[\d.]+(?:e-?\d+)?)\s*(cm|mm|in|pt|px|pc)?\s*$/i.exec(value)
    if (!m) return null
    const n = Number(m[1])
    switch ((m[2] || 'pt').toLowerCase()) {
        case 'cm': return n * PT_PER_CM
        case 'mm': return n * PT_PER_CM / 10
        case 'in': return n * 72
        case 'px': return n * 0.75
        case 'pc': return n * 12
        default: return n
    }
}

const cm = (pt) => (Math.round((pt / PT_PER_CM) * 1000) / 1000) + 'cm'

/** Textknoten nach ODF-Regeln: Leerraum zu einem Leerzeichen zusammenfassen */
const normText = (data) => data.replace(/[ \t\r\n]+/g, ' ')

const A = (el, ns, name) => (el && el.hasAttributeNS(ns, name)) ? el.getAttributeNS(ns, name) : null

/** Bekannte nicht-sichtbare Inline-Elemente: belegen keine Zeichenstelle */
const ZERO_WIDTH = new Set(['soft-page-break', 'bookmark', 'bookmark-start', 'bookmark-end', 'reference-mark', 'reference-mark-start', 'reference-mark-end', 'annotation', 'annotation-end', 'change', 'change-start', 'change-end', 'index-entry', 'alphabetical-index-mark', 'toc-mark', 'toc-mark-start', 'toc-mark-end', 'user-index-mark', 'bibliography-mark'])
/** Elemente mit Text darin, die wie ein Span behandelt werden */
const SPAN_LIKE = new Set(['span', 'a', 'meta', 'ruby', 'ruby-base'])

function setNsAttr(el, ns, qname, value) {
    el.setAttributeNS(ns, qname, value)
}

// ── Dokument ─────────────────────────────────────────────────────────────

/**
 * ODP-Datei laden.
 *
 * @param {Uint8Array} bytes
 * @returns {OdpDocument}
 */
export function loadOdp(bytes) {
    const pkg = openPackage(bytes)
    if (!pkg.has('content.xml') || !pkg.has('styles.xml')) {
        throw new OfficeError('not_a_presentation', 'Keine OpenDocument-Präsentation')
    }
    return new OdpDocument(pkg)
}

export class OdpDocument extends SlidesDocument {
    constructor(pkg) {
        super(pkg, 'odp')
        this._idx = []
        const mimetype = pkg.readText('mimetype')
        if (mimetype != null && !/opendocument\.presentation/.test(mimetype)) {
            throw new OfficeError('not_a_presentation', 'Keine OpenDocument-Präsentation')
        }
        try {
            this._buildModel()
        } catch (err) {
            if (err instanceof OfficeError) throw err
            throw new OfficeError('not_a_presentation', 'Präsentation nicht lesbar: ' + (err?.message || err))
        }
    }

    // ── Stile ────────────────────────────────────────────────────────────

    _styles() {
        const map = new Map()
        const fonts = new Map()
        for (const part of ['content.xml', 'styles.xml']) {
            const root = this.xml(part).documentElement
            const decls = kid(root, OFFICE, 'font-face-decls')
            for (const f of kids(decls, STYLE, 'font-face')) {
                const family = A(f, SVG, 'font-family')
                if (family && !fonts.has(A(f, STYLE, 'name'))) fonts.set(A(f, STYLE, 'name'), family.replace(/^'|'$/g, ''))
            }
            for (const sectionName of ['automatic-styles', 'styles']) {
                for (const el of kids(kid(root, OFFICE, sectionName))) {
                    const name = A(el, STYLE, 'name') ?? A(el, DRAW, 'name')
                    if (name == null) continue
                    let family = null
                    if (el.namespaceURI === STYLE && el.localName === 'style') family = A(el, STYLE, 'family')
                    else if (el.namespaceURI === TEXT && el.localName === 'list-style') family = 'list'
                    else if (el.namespaceURI === DRAW) family = el.localName
                    else if (el.namespaceURI === STYLE && el.localName === 'page-layout') family = 'page-layout'
                    if (family && !map.has(family + ':' + name)) map.set(family + ':' + name, el)
                }
            }
            for (const mp of kids(kid(root, OFFICE, 'master-styles'), STYLE, 'master-page')) {
                map.set('master:' + A(mp, STYLE, 'name'), mp)
            }
        }
        this._styleMap = map
        this._fonts = fonts
    }

    /** Stil samt Eltern, Wurzel zuerst */
    _chain(family, name) {
        const out = []
        for (let i = 0; i < 12 && name != null; i++) {
            const el = this._styleMap.get(family + ':' + name)
            if (!el) break
            out.unshift(el)
            name = A(el, STYLE, 'parent-style-name')
        }
        return out
    }

    _graphic(els, local = 'graphic-properties') {
        // Letzter Wert gewinnt; liefert eine Abfragefunktion
        const props = els.map((el) => kid(el, STYLE, local)).filter(Boolean)
        return (ns, name) => {
            let value = null
            for (const p of props) { const v = A(p, ns, name); if (v != null) value = v }
            return value
        }
    }

    _textProps(els, base = {}) {
        const out = { size: base.size ?? null, bold: base.bold ?? false, italic: base.italic ?? false, underline: base.underline ?? false, color: base.color ?? null, font: base.font ?? null, baseline: base.baseline ?? 0 }
        for (const el of els) {
            const tp = kid(el, STYLE, 'text-properties')
            if (!tp) continue
            const size = A(tp, FO, 'font-size')
            if (size) {
                if (size.endsWith('%')) out.size = (out.size ?? 18) * parseFloat(size) / 100
                else { const v = lengthPt(size); if (v != null) out.size = v }
            }
            const weight = A(tp, FO, 'font-weight')
            if (weight) out.bold = weight === 'bold' || Number(weight) >= 600
            const italic = A(tp, FO, 'font-style')
            if (italic) out.italic = italic === 'italic' || italic === 'oblique'
            const ul = A(tp, STYLE, 'text-underline-style')
            if (ul) out.underline = ul !== 'none'
            const color = A(tp, FO, 'color')
            if (color) out.color = color
            if (A(tp, STYLE, 'use-window-font-color') === 'true' && !color) out.color = null
            const fontName = A(tp, STYLE, 'font-name')
            const family = A(tp, FO, 'font-family')
            if (fontName) out.font = this._fonts.get(fontName) || fontName
            else if (family) out.font = family.replace(/^'|'$/g, '')
            const pos = A(tp, STYLE, 'text-position')
            if (pos) {
                if (/^super/.test(pos) || /^[1-9]/.test(pos)) out.baseline = 30
                else if (/^sub/.test(pos) || /^-/.test(pos)) out.baseline = -25
                if (/^0%/.test(pos)) out.baseline = 0
            }
        }
        return out
    }

    // ── Modell aufbauen ──────────────────────────────────────────────────

    _buildModel() {
        this._styles()
        this._backMap = new Map()
        const content = this.xml('content.xml')
        const body = kid(kid(content.documentElement, OFFICE, 'body'), OFFICE, 'presentation')
        if (!body) throw new OfficeError('not_a_presentation', 'Keine OpenDocument-Präsentation')
        this._body = body
        const pages = kids(body, DRAW, 'page')
        const counts = {}
        const bump = (key, n = 1) => { counts[key] = (counts[key] || 0) + n }
        const slides = []
        this._idx = []
        let notes = 0
        let comments = 0
        pages.forEach((page, i) => {
            const built = this._buildSlide(i, page, bump)
            slides.push(built.model)
            this._idx.push(built.idx)
            if (built.notes) notes++
            if (built.comments) comments++
        })
        this.slides = slides
        // Foliengröße aus dem Seitenformat des Masters der ersten Folie
        const first = pages[0]
        const master = this._styleMap.get('master:' + (first ? A(first, DRAW, 'master-page-name') : ''))
            || [...this._styleMap.entries()].find(([k]) => k.startsWith('master:'))?.[1]
        const layout = master ? this._styleMap.get('page-layout:' + A(master, STYLE, 'page-layout-name')) : null
        const props = kid(layout, STYLE, 'page-layout-properties')
        this.width = lengthPt(A(props, FO, 'page-width')) ?? 28 * PT_PER_CM
        this.height = lengthPt(A(props, FO, 'page-height')) ?? 15.75 * PT_PER_CM
        const warnings = []
        const add = (code, count) => { if (count) warnings.push({ code, count }) }
        add('charts', counts.charts)
        add('tables', counts.tables)
        add('groups', counts.groups)
        add('media', counts.media)
        add('ole', counts.ole)
        add('animations', counts.animations)
        add('transitions', counts.transitions)
        add('notes', notes)
        add('comments', comments)
        add('simplified', counts.simplified)
        add('unsupported', counts.unsupported)
        if (this.pkg.names().some((n) => /^(Basic|Scripts)\//.test(n))) warnings.push({ code: 'macros' })
        this.warnings = warnings
    }

    _buildSlide(index, page, bump) {
        const env = { slideNo: index + 1, bump }
        const els = []
        const shapes = []
        this._readShapes(page, env, (shape, el) => { shape.id = shapes.length; shapes.push(shape); els.push(el) })
        const masterName = A(page, DRAW, 'master-page-name')
        const master = this._styleMap.get('master:' + masterName)
        let back = []
        if (master) {
            if (this._backMap.has(masterName)) back = this._backMap.get(masterName)
            else {
                const benv = { slideNo: 0, bump: () => {}, back: true }
                this._readShapes(master, benv, (shape) => {
                    // Platzhalter des Masters (Titel, Fußzeile …) erscheinen nicht auf der Folie
                    if (!shape.ph) { shape.readonly = true; back.push(shape) }
                })
                this._backMap.set(masterName, back)
            }
        }
        // Hintergrund: Folienstil → Master
        const bg = this._background(A(page, DRAW, 'style-name')) || (master && this._background(A(master, DRAW, 'style-name')))
        if (kid(page, 'urn:oasis:names:tc:opendocument:xmlns:animation:1.0', 'par') || descendants(page, 'urn:oasis:names:tc:opendocument:xmlns:animation:1.0', 'seq').length) bump('animations')
        const pageStyle = this._styleMap.get('drawing-page:' + A(page, DRAW, 'style-name'))
        const dpp = kid(pageStyle, STYLE, 'drawing-page-properties')
        if (dpp && (dpp.getAttributeNS('urn:oasis:names:tc:opendocument:xmlns:smil-compatible:1.0', 'type') || A(dpp, PRES, 'duration'))) bump('transitions')
        const notesEl = kid(page, PRES, 'notes')
        const hasNotes = !!notesEl && descendants(notesEl, TEXT, 'p').some((p) => (p.textContent || '').trim() !== '')
        const hasComments = descendants(page, OFFICE, 'annotation').length > 0
        return {
            model: {
                index, name: A(page, DRAW, 'name') || '', part: 'content.xml',
                layoutName: A(master, STYLE, 'display-name') || masterName || '',
                background: bg || null, shapes, back,
            },
            idx: { page, els },
            notes: hasNotes,
            comments: hasComments,
        }
    }

    _background(styleName) {
        if (!styleName) return null
        const chain = this._chain('drawing-page', styleName)
        if (!chain.length) return null
        const get = this._graphic(chain, 'drawing-page-properties')
        const fill = get(DRAW, 'fill')
        if (fill === 'solid') return { color: get(DRAW, 'fill-color') || '#ffffff' }
        if (fill === 'bitmap') {
            const img = this._styleMap.get('fill-image:' + get(DRAW, 'fill-image-name'))
            const href = A(img, XLINK, 'href')
            if (href && this.pkg.has(href)) {
                const mime = mimeOf(href)
                if (mime) return { image: { key: href, mime, bytes: this.pkg.read(href) } }
            }
        }
        return null
    }

    // ── Formen lesen ─────────────────────────────────────────────────────

    _readShapes(container, env, emit) {
        for (const el of kids(container)) {
            const shape = this._readShape(el, env)
            if (shape) emit(shape, el)
        }
    }

    _readShape(el, env) {
        if (el.namespaceURI !== DRAW) return null
        switch (el.localName) {
            case 'frame': return this._readFrame(el, env)
            case 'custom-shape': case 'rect': case 'ellipse': return this._readSimple(el, env)
            case 'line': case 'connector': return this._readLine(el, env)
            case 'g': return this._readGroup(el, env)
            case 'path': case 'polygon': case 'polyline': case 'caption': case 'regular-polygon': case 'measure': {
                const r = this._rect(el)
                if (!r) return null
                env.bump('simplified')
                return this._base(el, r, 'placeholder', { label: 'shape' })
            }
            default: return null
        }
    }

    /** Lage eines Elements; berücksichtigt draw:transform (Drehung + Verschiebung) */
    _rect(el) {
        let w = lengthPt(A(el, SVG, 'width'))
        let h = lengthPt(A(el, SVG, 'height'))
        let x = lengthPt(A(el, SVG, 'x'))
        let y = lengthPt(A(el, SVG, 'y'))
        let rot = 0
        let transformed = false
        const tr = A(el, DRAW, 'transform')
        if (tr) {
            const rotate = /rotate\s*\(\s*([-\d.e]+)\s*\)/.exec(tr)
            const translate = /translate\s*\(\s*([-\d.e]+\w*)\s+([-\d.e]+\w*)\s*\)/.exec(tr)
            if (/skew|matrix|scale/.test(tr)) return null
            const angle = rotate ? Number(rotate[1]) : 0
            const tx = translate ? lengthPt(translate[1]) : 0
            const ty = translate ? lengthPt(translate[2]) : 0
            if (w == null || h == null) return null
            // Drehung um den Ursprung der Form, danach Verschiebung → Mitte
            const cx = tx + (w / 2) * Math.cos(angle) + (h / 2) * Math.sin(angle)
            const cy = ty - (w / 2) * Math.sin(angle) + (h / 2) * Math.cos(angle)
            x = cx - w / 2
            y = cy - h / 2
            rot = -angle * 180 / Math.PI
            transformed = true
        }
        if (x == null || y == null || w == null || h == null) return null
        return { x, y, w, h, rot, transformed }
    }

    _base(el, r, kind, extra = {}) {
        return {
            id: -1, kind, name: A(el, DRAW, 'name') || '',
            x: r.x, y: r.y, w: r.w, h: r.h, rot: r.rot || 0, flipH: false, flipV: false,
            inherited: false, readonly: false, ph: null,
            ...extra,
        }
    }

    _look(el) {
        // Füllung und Rand aus dem Grafikstil (bzw. Präsentationsstil)
        const names = [['graphic', A(el, DRAW, 'style-name')], ['presentation', A(el, PRES, 'style-name')]]
        const chains = []
        for (const [family, name] of names) if (name) chains.push(...this._chain(family, name))
        const get = this._graphic(chains)
        let fill = null
        const f = get(DRAW, 'fill')
        if (f === 'solid') fill = get(DRAW, 'fill-color') || '#ffffff'
        let stroke = null
        const s = get(DRAW, 'stroke')
        if (s && s !== 'none') {
            stroke = {
                color: get(SVG, 'stroke-color') || '#000000',
                width: lengthPt(get(SVG, 'stroke-width')) || 0.75,
                dash: s === 'dash' ? 'dash' : 'solid',
            }
        }
        const pad = (name, dflt) => lengthPt(get(FO, name)) ?? dflt
        const valign = get(DRAW, 'textarea-vertical-align')
        return {
            fill, stroke, chains, get,
            anchor: valign === 'middle' ? 'ctr' : valign === 'bottom' ? 'b' : 't',
            insets: { l: pad('padding-left', 7.2), t: pad('padding-top', 3.6), r: pad('padding-right', 7.2), b: pad('padding-bottom', 3.6) },
            wrap: get(FO, 'wrap-option') !== 'no-wrap',
        }
    }

    _readSimple(el, env) {
        const r = this._rect(el)
        if (!r) return null
        const look = this._look(el)
        let geom = 'rect'
        if (el.localName === 'ellipse') geom = 'ellipse'
        else if (el.localName === 'custom-shape') {
            const type = A(kid(el, DRAW, 'enhanced-geometry'), DRAW, 'type') || 'rectangle'
            if (/ellipse|circle/.test(type)) geom = 'ellipse'
            else if (/round/.test(type)) geom = 'roundRect'
            else if (!/rect/.test(type)) env.bump('simplified')
        }
        const hasText = kids(el).some((c) => c.namespaceURI === TEXT)
        const shape = this._base(el, r, hasText ? 'text' : 'shape', { geom, fill: look.fill, stroke: look.stroke })
        if (hasText) this._fillText(shape, el, el, look, env)
        return shape
    }

    _readLine(el, env) {
        const x1 = lengthPt(A(el, SVG, 'x1'))
        const y1 = lengthPt(A(el, SVG, 'y1'))
        const x2 = lengthPt(A(el, SVG, 'x2'))
        const y2 = lengthPt(A(el, SVG, 'y2'))
        if ([x1, y1, x2, y2].some((v) => v == null)) { env.bump('simplified'); return null }
        const look = this._look(el)
        const shape = this._base(el, { x: Math.min(x1, x2), y: Math.min(y1, y2), w: Math.abs(x2 - x1), h: Math.abs(y2 - y1) }, 'shape', {
            geom: 'line', stroke: look.stroke || { color: '#000000', width: 0.75, dash: 'solid' },
            flipH: x2 < x1, flipV: y2 < y1,
        })
        return shape
    }

    _readGroup(el, env) {
        env.bump('groups')
        const children = []
        this._readShapes(el, env, (s) => { s.readonly = true; children.push(s) })
        if (!children.length) return null
        const x0 = Math.min(...children.map((c) => c.x))
        const y0 = Math.min(...children.map((c) => c.y))
        const x1 = Math.max(...children.map((c) => c.x + c.w))
        const y1 = Math.max(...children.map((c) => c.y + c.h))
        return this._base(el, { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }, 'group', { children, movable: false })
    }

    _readFrame(el, env) {
        const r = this._rect(el)
        if (!r) return null
        const cls = A(el, PRES, 'class')
        const box = kid(el, DRAW, 'text-box')
        if (box) {
            const look = this._look(el)
            const shape = this._base(el, r, 'text', { geom: 'rect', fill: look.fill, stroke: look.stroke, ph: cls || null })
            this._fillText(shape, box, el, look, env)
            return shape
        }
        const object = kid(el, DRAW, 'object') || kid(el, DRAW, 'object-ole')
        if (object) {
            const href = (A(object, XLINK, 'href') || '').replace(/^\.\//, '')
            const sub = href ? this.pkg.readText(href + '/content.xml') : null
            if (sub && /<office:chart\b/.test(sub)) { env.bump('charts'); return this._base(el, r, 'placeholder', { label: 'chart' }) }
            env.bump('ole')
            return this._base(el, r, 'placeholder', { label: 'ole' })
        }
        if (kid(el, DRAW, 'plugin') || kid(el, DRAW, 'applet') || kid(el, DRAW, 'floating-frame')) {
            env.bump('media')
            return this._base(el, r, 'placeholder', { label: 'media' })
        }
        const table = kid(el, NS.table, 'table')
        if (table) {
            env.bump('tables')
            const rows = []
            for (const tr of descendants(table, NS.table, 'table-row')) {
                rows.push(kids(tr, NS.table, 'table-cell').map((tc) => ({
                    text: kids(tc, TEXT, 'p').map((p) => p.textContent).join('\n'), fill: null,
                })))
            }
            const cols = descendants(table, NS.table, 'table-column').map(() => r.w)
            return this._base(el, r, 'table', { rows, cols: cols.map(() => r.w / Math.max(1, cols.length)), rowHeights: rows.map(() => r.h / Math.max(1, rows.length)), readonly: true })
        }
        const img = kid(el, DRAW, 'image')
        if (img) {
            const href = A(img, XLINK, 'href') || ''
            const mime = mimeOf(href)
            if (mime && this.pkg.has(href)) {
                return this._base(el, r, 'image', { image: { key: href, mime, bytes: this.pkg.read(href) }, crop: null, stroke: this._look(el).stroke })
            }
            env.bump('unsupported')
            return this._base(el, r, 'placeholder', { label: 'image' })
        }
        env.bump('unsupported')
        return this._base(el, r, 'placeholder', { label: 'object' })
    }

    _fillText(shape, textRoot, frame, look, env) {
        shape.anchor = look.anchor
        shape.insets = look.insets
        shape.wrap = look.wrap
        shape.vertical = null
        shape.paragraphs = this._readParagraphs(textRoot, frame, look, env)
        shape.editable = !env.back
    }

    // ── Absätze ──────────────────────────────────────────────────────────

    /** Absätze eines Textbereichs in Dokumentreihenfolge: { unit, p, level, listStyle, index } */
    _collect(root) {
        const out = []
        const walk = (node, level, listStyle) => {
            for (const child of kids(node)) {
                if (child.namespaceURI !== TEXT) continue
                if (child.localName === 'p' || child.localName === 'h') {
                    const unit = node.localName === 'list-item' || node.localName === 'list-header'
                        ? (kids(node, TEXT, 'p').length + kids(node, TEXT, 'h').length > 1 ? child : node)
                        : child
                    out.push({ unit, p: child, level: Math.max(0, level), listStyle, inList: level >= 0 })
                } else if (child.localName === 'list') {
                    const style = A(child, TEXT, 'style-name') || listStyle
                    let n = 0
                    for (const item of kids(child)) {
                        if (item.namespaceURI !== TEXT || (item.localName !== 'list-item' && item.localName !== 'list-header')) continue
                        const before = out.length
                        walk(item, level + 1, style)
                        const start = A(item, TEXT, 'start-value')
                        if (start) n = Number(start) - 1
                        n++
                        for (let i = before; i < out.length; i++) if (out[i].number == null && out[i].level === level + 1) out[i].number = n
                    }
                }
            }
        }
        walk(root, -1, null)
        return out
    }

    /** Blätter eines Absatzes (Text, Leerzeichen, Tabs, Umbrüche, Felder) mit ihrem Stilstapel */
    _leaves(p) {
        const out = []
        const walk = (node, styles) => {
            for (let c = node.firstChild; c; c = c.nextSibling) {
                if (c.nodeType === 3) {
                    const text = normText(c.data)
                    if (text === '' || (/^\s+$/.test(c.data) && /[\r\n]/.test(c.data) && kids(node).length)) continue
                    out.push({ node: c, kind: 'text', text, len: text.length, styles })
                } else if (c.nodeType === 1 && c.namespaceURI === TEXT) {
                    const name = c.localName
                    if (name === 's') { const n = Number(A(c, TEXT, 'c') || 1); out.push({ node: c, kind: 's', text: ' '.repeat(n), len: n, styles }) }
                    else if (name === 'tab') out.push({ node: c, kind: 'tab', text: '\t', len: 1, styles })
                    else if (name === 'line-break') out.push({ node: c, kind: 'br', text: BREAK_CHAR, len: 1, styles })
                    else if (SPAN_LIKE.has(name)) walk(c, name === 'span' && A(c, TEXT, 'style-name') ? [...styles, A(c, TEXT, 'style-name')] : styles)
                    else if (!ZERO_WIDTH.has(name)) out.push({ node: c, kind: 'atom', text: FIELD_CHAR, len: 1, styles, display: c.textContent || '' })
                } else if (c.nodeType === 1 && c.namespaceURI === DRAW) {
                    out.push({ node: c, kind: 'atom', text: FIELD_CHAR, len: 1, styles, display: '' })
                }
            }
        }
        walk(p, [])
        return out
    }

    _listLevel(styleName, level) {
        const style = this._styleMap.get('list:' + styleName)
        if (!style) return null
        return kids(style).find((l) => A(l, TEXT, 'level') === String(level + 1)) || null
    }

    _readParagraphs(root, frame, look, env) {
        const result = []
        const counters = {}
        const textStyleName = A(frame, DRAW, 'text-style-name')
        const frameStyle = textStyleName ? this._chain('paragraph', textStyleName) : []
        for (const item of this._collect(root)) {
            const pStyleName = A(item.p, TEXT, 'style-name')
            const pChain = pStyleName ? this._chain('paragraph', pStyleName) : []
            // Grundformat: Präsentationsstil (bei Gliederung je Ebene), Form-Standard, Absatzstil
            const presChains = look.chains.filter((el) => A(el, STYLE, 'family') === 'presentation').map((el) => {
                const name = A(el, STYLE, 'name')
                if (item.inList && /outline\d$/.test(name)) {
                    const alt = this._styleMap.get('presentation:' + name.replace(/\d$/, String(Math.min(item.level + 1, 9))))
                    if (alt) return this._chain('presentation', A(alt, STYLE, 'name'))
                }
                return [el]
            }).flat()
            const base = this._textProps([...presChains, ...frameStyle, ...pChain])
            const paraProps = this._graphic([...presChains, ...frameStyle, ...pChain], 'paragraph-properties')
            const leaves = this._leaves(item.p)
            const runs = []
            let text = ''
            for (const leaf of leaves) {
                const styleEls = leaf.styles.map((n) => this._chain('text', n)).flat()
                const rp = this._textProps(styleEls, base)
                if (leaf.kind === 'br') runs.push({ type: 'br', text: '\n', len: 1, ...rp })
                else if (leaf.kind === 'atom') {
                    let shown = leaf.display
                    if (leaf.node.localName === 'page-number' && env.slideNo) shown = String(env.slideNo)
                    runs.push({ type: 'field', text: shown, len: 1, ...rp })
                } else runs.push({ type: 'text', text: leaf.text, len: leaf.len, ...rp })
                text += leaf.text
            }
            // Aufzählung und Einzug
            let bullet = null
            let marL = lengthPt(paraProps(FO, 'margin-left')) ?? 0
            let indent = lengthPt(paraProps(FO, 'text-indent')) ?? 0
            if (item.inList && item.listStyle) {
                const lvl = this._listLevel(item.listStyle, item.level)
                if (lvl) {
                    const lp = kid(lvl, STYLE, 'list-level-properties')
                    const la = kid(lp, STYLE, 'list-level-label-alignment')
                    if (la) { marL = lengthPt(A(la, FO, 'margin-left')) ?? marL; indent = lengthPt(A(la, FO, 'text-indent')) ?? indent }
                    else if (lp) {
                        const before = lengthPt(A(lp, TEXT, 'space-before')) ?? 0
                        const width = lengthPt(A(lp, TEXT, 'min-label-width')) ?? 0
                        marL = before + width
                        indent = -width
                    }
                    if (text.length) {
                        if (lvl.localName === 'list-level-style-bullet') bullet = A(lvl, TEXT, 'bullet-char') || '•'
                        else if (lvl.localName === 'list-level-style-number') {
                            counters[item.level] = (item.number ?? ((counters[item.level] || 0) + 1))
                            bullet = (A(lvl, STYLE, 'num-prefix') || '') + numberFormat(counters[item.level], A(lvl, STYLE, 'num-format')) + (A(lvl, STYLE, 'num-suffix') ?? '.')
                            if (!A(lvl, STYLE, 'num-format')) bullet = null
                        } else if (lvl.localName === 'list-level-style-image') bullet = '•'
                    }
                    if (bullet == null) for (const k of Object.keys(counters)) if (Number(k) >= item.level) delete counters[k]
                }
            }
            const align = { start: 'l', left: 'l', end: 'r', right: 'r', center: 'ctr', justify: 'just' }[paraProps(FO, 'text-align')] || 'l'
            const lh = paraProps(FO, 'line-height')
            const size = base.size ?? 18
            result.push({
                id: result.length, level: item.level, align, marL, indent, bullet, bulletColor: null,
                lineHeight: lh && lh.endsWith('%') ? parseFloat(lh) / 100 : null, lineHeightPt: null,
                spaceBefore: lengthPt(paraProps(FO, 'margin-top')) ?? 0, spaceAfter: lengthPt(paraProps(FO, 'margin-bottom')) ?? 0,
                size, color: base.color || '#000000', font: base.font, runs: runs.map((r) => ({ ...r, color: r.color || '#000000', size: r.size ?? size })), text,
            })
        }
        return result
    }

    // ── Layouts ──────────────────────────────────────────────────────────

    /** Vorhandene Folienmaster: { key, name } */
    listLayouts() {
        const out = []
        for (const [key, el] of this._styleMap) {
            if (key.startsWith('master:')) out.push({ key: key.slice(7), name: A(el, STYLE, 'display-name') || key.slice(7) })
        }
        return out
    }

    // ── Operationen: Text ────────────────────────────────────────────────

    _shapeEl(slide, shape) {
        const el = this._idx[slide]?.els[shape]
        if (!el) throw new OfficeError('shape_not_found', 'Form nicht gefunden')
        return el
    }

    _textRoot(el) {
        return el.localName === 'frame' ? kid(el, DRAW, 'text-box') : el
    }

    _encode(doc, text) {
        const nodes = []
        const segments = text.split(BREAK_CHAR)
        segments.forEach((segment, si) => {
            if (si > 0) nodes.push(doc.createElementNS(TEXT, 'text:line-break'))
            const tokens = segment.split(/(\t| +)/).filter((t) => t !== '')
            let buffer = ''
            let atStart = true
            const flush = () => { if (buffer) { nodes.push(doc.createTextNode(buffer)); buffer = '' } }
            for (const token of tokens) {
                if (token === '\t') { flush(); nodes.push(doc.createElementNS(TEXT, 'text:tab')); atStart = false }
                else if (/^ +$/.test(token)) {
                    const n = token.length
                    if (atStart) {
                        flush()
                        const s = doc.createElementNS(TEXT, 'text:s')
                        if (n > 1) s.setAttributeNS(TEXT, 'text:c', String(n))
                        nodes.push(s)
                    } else if (n === 1) buffer += ' '
                    else {
                        buffer += ' '
                        flush()
                        const s = doc.createElementNS(TEXT, 'text:s')
                        s.setAttributeNS(TEXT, 'text:c', String(n - 1))
                        nodes.push(s)
                    }
                    atStart = false
                } else { buffer += token; atStart = false }
            }
            flush()
        })
        return nodes
    }

    _adapter() {
        return {
            paras: (root) => this._collect(root).map((u) => u.unit),
            text: (unit) => this._leaves(this._pOf(unit)).map((l) => l.text).join(''),
            setText: (unit, text) => this._setParaText(this._pOf(unit), text),
            clone: (unit) => {
                const copy = unit.cloneNode(true)
                if (copy.localName === 'list-item' || copy.localName === 'list-header') {
                    for (const nested of kids(copy, TEXT, 'list')) copy.removeChild(nested)
                }
                return copy
            },
            blank: () => this._body.ownerDocument.createElementNS(TEXT, 'text:p'),
            remove: (unit) => {
                let parent = unit.parentNode
                parent.removeChild(unit)
                while (parent && (parent.localName === 'list' || parent.localName === 'list-item') && !kids(parent).length) {
                    const up = parent.parentNode
                    up.removeChild(parent)
                    parent = up
                }
            },
            append: (root, unit) => {
                if (root.localName === 'text-box') root.appendChild(unit)
                else root.insertBefore(unit, root.firstChild)
            },
        }
    }

    _pOf(unit) {
        if (unit.localName === 'p' || unit.localName === 'h') return unit
        return kids(unit, TEXT, 'p')[0] || kids(unit, TEXT, 'h')[0]
    }

    _applyParagraphs(slide, shape, items) {
        const el = this._shapeEl(slide, shape)
        const root = this._textRoot(el)
        if (!root) throw new OfficeError('shape_not_found', 'Kein Textfeld')
        const changed = applyParagraphItems(this._adapter(), root, items)
        if (changed) this.touch('content.xml')
        return changed
    }

    _setParaText(p, newText) {
        const doc = p.ownerDocument
        const leaves = this._leaves(p)
        const old = leaves.map((l) => l.text).join('')
        const { start, endA, endB } = diffRange(old, newText)
        const ins = newText.slice(start, endB).split(FIELD_CHAR).join('')
        let pos = 0
        const ranges = leaves.map((l) => { const r = { l, lo: pos, hi: pos + l.len, text: l.text }; pos += l.len; return r })
        const editable = (r) => r.l.kind === 'text' || r.l.kind === 's' || r.l.kind === 'tab'
        let anchor = ranges.find((r) => editable(r) && r.lo < start && start <= r.hi)
            || ranges.find((r) => editable(r) && r.lo === start)
        if (!anchor) for (const r of ranges) if (editable(r) && r.hi <= start) anchor = r
        if (!anchor) anchor = ranges.find((r) => editable(r)) || null
        for (const r of ranges) {
            const from = Math.max(start, r.lo)
            const to = Math.min(endA, r.hi)
            if (to <= from) continue
            if (editable(r)) { r.text = r.text.slice(0, from - r.lo) + r.text.slice(to - r.lo); r.changed = true }
            else r.remove = true
        }
        let placed = null
        if (ins && anchor) {
            const at = Math.max(0, Math.min(anchor.text.length, start - anchor.lo))
            anchor.text = anchor.text.slice(0, at) + ins + anchor.text.slice(at)
            anchor.changed = true
            placed = anchor
        }
        for (const r of ranges) {
            if (r.remove) { r.l.node.parentNode.removeChild(r.l.node); continue }
            if (!r.changed) continue
            const parent = r.l.node.parentNode
            if (r.text === '') { parent.removeChild(r.l.node); continue }
            for (const node of this._encode(doc, r.text)) parent.insertBefore(node, r.l.node)
            parent.removeChild(r.l.node)
        }
        if (ins && !placed) {
            // Absatz ohne Text: in den innersten leeren Span (trägt oft das Format) oder in den Absatz
            let host = p
            for (let el = kids(p, TEXT, 'span')[0]; el; el = kids(el, TEXT, 'span')[0]) host = el
            const before = ranges.filter((r) => r.hi <= start).pop()
            const nodes = this._encode(doc, ins)
            if (before && before.l.node.parentNode) {
                const ref = before.l.node.nextSibling
                for (const n of nodes) before.l.node.parentNode.insertBefore(n, ref)
            } else {
                const first = ranges[0]
                for (const n of nodes) {
                    if (first?.l.node.parentNode) first.l.node.parentNode.insertBefore(n, first.l.node)
                    else host.appendChild(n)
                }
            }
        }
    }

    // ── Formate ──────────────────────────────────────────────────────────

    _newStyleName(prefix) {
        let n = 1
        while (this._styleMap.has('text:' + prefix + n) || this._styleMap.has('graphic:' + prefix + n)) n++
        return prefix + n
    }

    /** Automatischen Textstil anlegen, der `base` übernimmt und eine Eigenschaft setzt */
    _deriveStyle(base, prop, value) {
        const cache = this._deriveCache || (this._deriveCache = new Map())
        const key = base + '|' + prop + '|' + value
        if (cache.has(key)) return cache.get(key)
        const content = this.xml('content.xml')
        const autos = kid(content.documentElement, OFFICE, 'automatic-styles')
        const name = this._newStyleName('OSERPT')
        const style = content.createElementNS(STYLE, 'style:style')
        style.setAttributeNS(STYLE, 'style:name', name)
        style.setAttributeNS(STYLE, 'style:family', 'text')
        const baseEl = base ? this._styleMap.get('text:' + base) : null
        const tp = content.createElementNS(STYLE, 'style:text-properties')
        if (baseEl) {
            const inContent = baseEl.ownerDocument === content && baseEl.parentNode === autos
            if (inContent) {
                const parent = A(baseEl, STYLE, 'parent-style-name')
                if (parent) style.setAttributeNS(STYLE, 'style:parent-style-name', parent)
                const old = kid(baseEl, STYLE, 'text-properties')
                if (old) for (const a of Array.from(old.attributes)) tp.setAttributeNS(a.namespaceURI, a.name, a.value)
            } else style.setAttributeNS(STYLE, 'style:parent-style-name', base)
        }
        if (prop === 'bold') for (const n of ['fo:font-weight', 'style:font-weight-asian', 'style:font-weight-complex']) tp.setAttributeNS(n.startsWith('fo') ? FO : STYLE, n, value ? 'bold' : 'normal')
        if (prop === 'italic') for (const n of ['fo:font-style', 'style:font-style-asian', 'style:font-style-complex']) tp.setAttributeNS(n.startsWith('fo') ? FO : STYLE, n, value ? 'italic' : 'normal')
        if (prop === 'underline') {
            tp.setAttributeNS(STYLE, 'style:text-underline-style', value ? 'solid' : 'none')
            if (value) {
                tp.setAttributeNS(STYLE, 'style:text-underline-width', 'auto')
                tp.setAttributeNS(STYLE, 'style:text-underline-color', 'font-color')
            }
        }
        style.appendChild(tp)
        autos.appendChild(style)
        this._styleMap.set('text:' + name, style)
        cache.set(key, name)
        return name
    }

    _setFormat(slide, shape, paraIndex, start, end, prop, value) {
        if (end <= start) return false
        const el = this._shapeEl(slide, shape)
        const unit = this._collect(this._textRoot(el))[paraIndex]
        if (!unit) throw new OfficeError('shape_not_found', 'Absatz nicht gefunden')
        this._deriveCache = new Map()
        const doc = unit.p.ownerDocument
        let pos = 0
        let changed = false
        for (const leaf of this._leaves(unit.p)) {
            const lo = pos
            const hi = pos + leaf.len
            pos = hi
            if (!['text', 's', 'tab'].includes(leaf.kind) || hi <= start || lo >= end) continue
            const from = Math.max(start, lo) - lo
            const to = Math.min(end, hi) - lo
            const baseName = leaf.styles[leaf.styles.length - 1] || null
            const spanStyle = this._deriveStyle(baseName, prop, value)
            const parent = leaf.node.parentNode
            const span = doc.createElementNS(TEXT, 'text:span')
            span.setAttributeNS(TEXT, 'text:style-name', spanStyle)
            for (const n of this._encode(doc, leaf.text.slice(from, to))) span.appendChild(n)
            const pre = this._encode(doc, leaf.text.slice(0, from))
            const post = this._encode(doc, leaf.text.slice(to))
            // Führende Leerzeichen der Teilstücke dürfen nicht zusammenfallen: Rand sauber halten
            for (const n of pre) parent.insertBefore(n, leaf.node)
            parent.insertBefore(span, leaf.node)
            for (const n of post) parent.insertBefore(n, leaf.node)
            parent.removeChild(leaf.node)
            changed = true
        }
        if (changed) this.touch('content.xml')
        return changed
    }

    // ── Operationen: Formen ──────────────────────────────────────────────

    _moveShape(slide, shape, rect) {
        const el = this._shapeEl(slide, shape)
        const cur = this.slides[slide].shapes[shape]
        if (cur.movable === false) throw new OfficeError('not_movable', 'Diese Form lässt sich nicht verschieben')
        const next = { x: cur.x, y: cur.y, w: cur.w, h: cur.h, ...rect }
        if (Math.abs(next.x - cur.x) < 0.01 && Math.abs(next.y - cur.y) < 0.01 && Math.abs(next.w - cur.w) < 0.01 && Math.abs(next.h - cur.h) < 0.01) return false
        if (el.localName === 'line' || el.localName === 'connector') {
            const mapX = (v) => next.x + (v - cur.x) * (cur.w ? next.w / cur.w : 1)
            const mapY = (v) => next.y + (v - cur.y) * (cur.h ? next.h / cur.h : 1)
            for (const [name, fn] of [['x1', mapX], ['x2', mapX], ['y1', mapY], ['y2', mapY]]) {
                const v = lengthPt(A(el, SVG, name))
                if (v != null) el.setAttributeNS(SVG, 'svg:' + name, cm(fn(v)))
            }
        } else if (A(el, DRAW, 'transform')) {
            const tr = A(el, DRAW, 'transform')
            const angle = -(cur.rot || 0) * Math.PI / 180
            const w = Math.max(1, next.w)
            const h = Math.max(1, next.h)
            const cx = next.x + w / 2
            const cy = next.y + h / 2
            const tx = cx - (w / 2) * Math.cos(angle) - (h / 2) * Math.sin(angle)
            const ty = cy + (w / 2) * Math.sin(angle) - (h / 2) * Math.cos(angle)
            const rotate = /rotate\s*\([^)]*\)/.exec(tr)
            el.setAttributeNS(DRAW, 'draw:transform', `${rotate ? rotate[0] : 'rotate (0)'} translate (${cm(tx)} ${cm(ty)})`)
            el.setAttributeNS(SVG, 'svg:width', cm(w))
            el.setAttributeNS(SVG, 'svg:height', cm(h))
        } else {
            el.setAttributeNS(SVG, 'svg:x', cm(next.x))
            el.setAttributeNS(SVG, 'svg:y', cm(next.y))
            el.setAttributeNS(SVG, 'svg:width', cm(Math.max(1, next.w)))
            el.setAttributeNS(SVG, 'svg:height', cm(Math.max(1, next.h)))
        }
        // Platzhalter verlieren die Bindung an das Layout, sobald sie verschoben sind
        if (A(el, PRES, 'class')) el.setAttributeNS(PRES, 'presentation:user-transformed', 'true')
        this.touch('content.xml')
        return true
    }

    _addTextbox(slide, rect, text) {
        const content = this.xml('content.xml')
        const idx = this._idx[slide]
        const r = { x: this.width * 0.1, y: this.height * 0.4, w: this.width * 0.8, h: Math.max(36, this.height * 0.1), ...rect }
        let styleName = [...this._styleMap.keys()].find((k) => k === 'graphic:OSERPtb')
        if (!styleName) {
            const autos = kid(content.documentElement, OFFICE, 'automatic-styles')
            const style = content.createElementNS(STYLE, 'style:style')
            style.setAttributeNS(STYLE, 'style:name', 'OSERPtb')
            style.setAttributeNS(STYLE, 'style:family', 'graphic')
            if (this._styleMap.has('graphic:standard')) style.setAttributeNS(STYLE, 'style:parent-style-name', 'standard')
            const gp = content.createElementNS(STYLE, 'style:graphic-properties')
            gp.setAttributeNS(DRAW, 'draw:stroke', 'none')
            gp.setAttributeNS(DRAW, 'draw:fill', 'none')
            gp.setAttributeNS(DRAW, 'draw:auto-grow-height', 'false')
            gp.setAttributeNS(DRAW, 'draw:auto-grow-width', 'false')
            gp.setAttributeNS(FO, 'fo:wrap-option', 'wrap')
            style.appendChild(gp)
            autos.appendChild(style)
            this._styleMap.set('graphic:OSERPtb', style)
        }
        const frame = content.createElementNS(DRAW, 'draw:frame')
        frame.setAttributeNS(DRAW, 'draw:style-name', 'OSERPtb')
        frame.setAttributeNS(DRAW, 'draw:layer', 'layout')
        frame.setAttributeNS(SVG, 'svg:width', cm(r.w))
        frame.setAttributeNS(SVG, 'svg:height', cm(r.h))
        frame.setAttributeNS(SVG, 'svg:x', cm(r.x))
        frame.setAttributeNS(SVG, 'svg:y', cm(r.y))
        const box = content.createElementNS(DRAW, 'draw:text-box')
        const p = content.createElementNS(TEXT, 'text:p')
        if (text) for (const n of this._encode(content, text)) p.appendChild(n)
        box.appendChild(p)
        frame.appendChild(box)
        // Vor den Notizen der Folie einfügen (die kommen immer zuletzt)
        const notes = kid(idx.page, PRES, 'notes')
        idx.page.insertBefore(frame, notes)
        this.touch('content.xml')
        return idx.els.length
    }

    _hrefs(node) {
        const out = new Set()
        const walk = (n) => {
            const href = A(n, XLINK, 'href')
            if (href && !/^[a-z]+:/i.test(href)) out.add(href.replace(/^\.\//, ''))
            for (const c of kids(n)) walk(c)
        }
        walk(node)
        return out
    }

    /** Bilder und Objekte entfernen, auf die nichts mehr verweist */
    _gcHrefs(hrefs) {
        this._flush()
        const stillUsed = (href) => ['content.xml', 'styles.xml'].some((part) => {
            const text = this.pkg.readText(part) || ''
            return text.includes(`"${href}"`) || text.includes(`"./${href}"`)
        })
        const manifest = this.xml('META-INF/manifest.xml')
        for (const href of hrefs) {
            if (stillUsed(href)) continue
            const isObject = /^Object \d+$/.test(href)
            const doomed = this.pkg.names().filter((n) => n === href || (isObject && n.startsWith(href + '/'))
                || (isObject && n === 'ObjectReplacements/' + href))
            for (const n of doomed) this.pkg.remove(n)
            if (manifest) {
                for (const entry of kids(manifest.documentElement, MANIFEST, 'file-entry')) {
                    const path = A(entry, MANIFEST, 'full-path') || ''
                    if (doomed.includes(path) || (isObject && (path === href + '/' || path.startsWith(href + '/') || path === 'ObjectReplacements/' + href))) {
                        entry.parentNode.removeChild(entry)
                    }
                }
                this.touch('META-INF/manifest.xml')
            }
        }
    }

    _deleteShape(slide, shape) {
        const el = this._shapeEl(slide, shape)
        const hrefs = this._hrefs(el)
        el.parentNode.removeChild(el)
        this.touch('content.xml')
        if (hrefs.size) this._gcHrefs(hrefs)
        return true
    }

    // ── Operationen: Folien ──────────────────────────────────────────────

    _uniquePageName(base) {
        const names = new Set(kids(this._body, DRAW, 'page').map((p) => A(p, DRAW, 'name')))
        if (!names.has(base)) return base
        for (let n = 2; ; n++) if (!names.has(`${base} (${n})`)) return `${base} (${n})`
    }

    _copyObject(href) {
        let n = 1
        while (this.pkg.names().some((name) => name.startsWith(`Object ${n}/`) || name === `Object ${n}`)) n++
        const newHref = `Object ${n}`
        const manifest = this.xml('META-INF/manifest.xml')
        for (const name of this.pkg.names()) {
            let target = null
            if (name.startsWith(href + '/')) target = newHref + name.slice(href.length)
            else if (name === 'ObjectReplacements/' + href) target = 'ObjectReplacements/' + newHref
            if (!target) continue
            this.pkg.write(target, this.pkg.read(name))
        }
        if (manifest) {
            for (const entry of kids(manifest.documentElement, MANIFEST, 'file-entry')) {
                const path = A(entry, MANIFEST, 'full-path') || ''
                let target = null
                if (path === href + '/' || path.startsWith(href + '/')) target = newHref + path.slice(href.length)
                else if (path === 'ObjectReplacements/' + href) target = 'ObjectReplacements/' + newHref
                if (!target) continue
                const copy = entry.cloneNode(true)
                copy.setAttributeNS(MANIFEST, 'manifest:full-path', target)
                entry.parentNode.appendChild(copy)
            }
            this.touch('META-INF/manifest.xml')
        }
        return newHref
    }

    _duplicateSlide(index) {
        const page = this._idx[index]?.page
        if (!page) throw new OfficeError('slide_not_found', 'Folie nicht gefunden')
        const copy = page.cloneNode(true)
        copy.setAttributeNS(DRAW, 'draw:name', this._uniquePageName(A(page, DRAW, 'name') || 'Folie'))
        const strip = (n) => {
            for (const [ns, name] of [[NS.xml, 'id'], [DRAW, 'id']]) if (n.hasAttributeNS(ns, name)) n.removeAttributeNS(ns, name)
            for (const c of kids(n)) strip(c)
        }
        strip(copy)
        // Eingebettete Objekte (Diagramme) bekommen eigene Kopien
        for (const el of [...descendants(copy, DRAW, 'object'), ...descendants(copy, DRAW, 'object-ole')]) {
            const href = (A(el, XLINK, 'href') || '').replace(/^\.\//, '')
            if (href && this.pkg.names().some((n) => n.startsWith(href + '/'))) el.setAttributeNS(XLINK, 'xlink:href', './' + this._copyObject(href))
        }
        for (const el of descendants(copy, DRAW, 'image')) {
            const href = A(el, XLINK, 'href') || ''
            const m = /^\.?\/?ObjectReplacements\/(Object \d+)$/.exec(href)
            if (m) {
                const obj = descendants(copy, DRAW, 'object')[0]
                const newHref = obj && (A(obj, XLINK, 'href') || '').replace(/^\.\//, '')
                if (newHref) el.setAttributeNS(XLINK, 'xlink:href', './ObjectReplacements/' + newHref)
            }
        }
        page.parentNode.insertBefore(copy, page.nextSibling)
        this.touch('content.xml')
        return true
    }

    _deleteSlide(index) {
        const page = this._idx[index]?.page
        if (!page) throw new OfficeError('slide_not_found', 'Folie nicht gefunden')
        const hrefs = this._hrefs(page)
        page.parentNode.removeChild(page)
        this.touch('content.xml')
        if (hrefs.size) this._gcHrefs(hrefs)
        return true
    }

    _moveSlide(from, to) {
        const pages = this._idx.map((i) => i.page)
        const moving = pages[from]
        const parent = moving.parentNode
        parent.removeChild(moving)
        const rest = pages.filter((_, i) => i !== from)
        parent.insertBefore(moving, to >= rest.length ? rest[rest.length - 1].nextSibling : rest[to])
        this.touch('content.xml')
        return true
    }

    _addSlide(after, layoutKey) {
        const ref = this._idx[Math.max(0, Math.min(after, this._idx.length - 1))]?.page
        const content = this.xml('content.xml')
        const page = content.createElementNS(DRAW, 'draw:page')
        page.setAttributeNS(DRAW, 'draw:name', this._uniquePageName('Folie ' + (this._idx.length + 1)))
        const style = A(ref, DRAW, 'style-name')
        if (style) page.setAttributeNS(DRAW, 'draw:style-name', style)
        const master = layoutKey && this._styleMap.has('master:' + layoutKey) ? layoutKey : A(ref, DRAW, 'master-page-name')
        if (master) page.setAttributeNS(DRAW, 'draw:master-page-name', master)
        if (ref) ref.parentNode.insertBefore(page, ref.nextSibling)
        else this._body.insertBefore(page, this._body.firstChild)
        this.touch('content.xml')
        return true
    }
}

function numberFormat(n, format) {
    const alpha = (k) => { let out = ''; while (k > 0) { k--; out = String.fromCharCode(97 + (k % 26)) + out; k = Math.floor(k / 26) } return out }
    const roman = (k) => {
        const table = [[1000, 'm'], [900, 'cm'], [500, 'd'], [400, 'cd'], [100, 'c'], [90, 'xc'], [50, 'l'], [40, 'xl'], [10, 'x'], [9, 'ix'], [5, 'v'], [4, 'iv'], [1, 'i']]
        let out = ''
        for (const [v, s] of table) while (k >= v) { out += s; k -= v }
        return out
    }
    switch (format) {
        case 'a': return alpha(n)
        case 'A': return alpha(n).toUpperCase()
        case 'i': return roman(n)
        case 'I': return roman(n).toUpperCase()
        case '': case null: case undefined: return ''
        default: return String(n)
    }
}

