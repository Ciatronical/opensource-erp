// src/core/lib/office/pptx.js
//
// PowerPoint-Dateien (PPTX) lesen und gezielt ändern. Das Modell für die
// Oberfläche entsteht nur zum Anzeigen; geschrieben wird immer direkt ins
// vorhandene XML der betroffenen Folie (Flicken statt Neuschreiben). Master,
// Layouts, Themen, Animationen, Diagramme, SmartArt, Medien und Notizen
// bleiben Byte für Byte erhalten.
//
// Einheiten im Modell: Punkt (1 pt = 12700 EMU).

import { openPackage, OfficeError } from './package.js'
import { NS, kids, kid, descendants, attr, parseXml } from './xml.js'
import {
    SlidesDocument, applyParagraphItems, diffRange, mimeOf, resolvePath, FIELD_CHAR, BREAK_CHAR,
} from './slides-core.js'

const A = NS.a
const P = NS.p
const R = NS.r
const EMU = 12700
const REL_TYPE = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/'
const CT = 'http://schemas.openxmlformats.org/package/2006/content-types'
/** Teile, die genau einer Folie gehören und mit ihr kopiert bzw. gelöscht werden */
const OWNED = ['ppt/charts/', 'ppt/diagrams/', 'ppt/embeddings/', 'ppt/ink/', 'ppt/drawings/', 'ppt/notesSlides/', 'ppt/media/']
/** Davon werden beim Duplizieren echt kopiert (Medien bleiben gemeinsam, Notizen entfallen) */
const COPY_OWNED = ['ppt/charts/', 'ppt/diagrams/', 'ppt/embeddings/', 'ppt/ink/', 'ppt/drawings/']

// ── Kleine Helfer ────────────────────────────────────────────────────────

const num = (value, fallback = null) => {
    if (value == null || value === '') return fallback
    const n = Number(value)
    return Number.isFinite(n) ? n : fallback
}
const flag = (value) => value === '1' || value === 'true'

function relsName(part) {
    const i = part.lastIndexOf('/')
    return part.slice(0, i + 1) + '_rels/' + part.slice(i + 1) + '.rels'
}

function relPath(fromPart, toPart) {
    const from = fromPart.split('/').slice(0, -1)
    const to = toPart.split('/')
    while (from.length && to.length > 1 && from[0] === to[0]) { from.shift(); to.shift() }
    return '../'.repeat(from.length) + to.join('/')
}

function setText(el, text) {
    while (el.firstChild) el.removeChild(el.firstChild)
    if (text !== '') el.appendChild(el.ownerDocument.createTextNode(text))
}

/** Element mit Namensraum aus Präfix (a, p, r) erzeugen */
function mk(doc, qname, attrs = {}, ...children) {
    const [prefix, local] = qname.split(':')
    const el = doc.createElementNS(NS[prefix], qname)
    for (const [key, value] of Object.entries(attrs)) {
        if (value == null) continue
        if (key.startsWith('r:')) el.setAttributeNS(R, key, String(value))
        else el.setAttribute(key, String(value))
    }
    for (const child of children) if (child) el.appendChild(child)
    return el
}

/** Nummerierung einer Aufzählung (arabicPeriod, alphaLcParenR, romanUcPeriod …) */
function autoNumber(n, type) {
    const alpha = (k) => { let out = ''; while (k > 0) { k--; out = String.fromCharCode(97 + (k % 26)) + out; k = Math.floor(k / 26) } return out }
    const roman = (k) => {
        const table = [[1000, 'm'], [900, 'cm'], [500, 'd'], [400, 'cd'], [100, 'c'], [90, 'xc'], [50, 'l'], [40, 'xl'], [10, 'x'], [9, 'ix'], [5, 'v'], [4, 'iv'], [1, 'i']]
        let out = ''
        for (const [v, s] of table) while (k >= v) { out += s; k -= v }
        return out
    }
    let body
    if (/^alphaLc/.test(type)) body = alpha(n)
    else if (/^alphaUc/.test(type)) body = alpha(n).toUpperCase()
    else if (/^romanLc/.test(type)) body = roman(n)
    else if (/^romanUc/.test(type)) body = roman(n).toUpperCase()
    else body = String(n)
    if (/ParenBoth/.test(type)) return '(' + body + ')'
    if (/ParenR/.test(type)) return body + ')'
    if (/Plain/.test(type)) return body
    return body + '.'
}

// ── Farben ───────────────────────────────────────────────────────────────

const PRESET_COLORS = {
    black: '000000', white: 'FFFFFF', red: 'FF0000', green: '008000', blue: '0000FF', yellow: 'FFFF00',
    gray: '808080', grey: '808080', orange: 'FFA500', purple: '800080', cyan: '00FFFF', magenta: 'FF00FF',
    darkblue: '00008B', darkred: '8B0000', darkgreen: '006400', lightgray: 'D3D3D3', silver: 'C0C0C0',
}

function hexToRgb(hex) {
    const h = hex.replace('#', '')
    return [parseInt(h.slice(0, 2), 16), parseInt(h.slice(2, 4), 16), parseInt(h.slice(4, 6), 16)]
}

function rgbToHsl([r, g, b]) {
    r /= 255; g /= 255; b /= 255
    const max = Math.max(r, g, b)
    const min = Math.min(r, g, b)
    const l = (max + min) / 2
    let h = 0
    let s = 0
    if (max !== min) {
        const d = max - min
        s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
        if (max === r) h = (g - b) / d + (g < b ? 6 : 0)
        else if (max === g) h = (b - r) / d + 2
        else h = (r - g) / d + 4
        h /= 6
    }
    return [h, s, l]
}

function hslToRgb([h, s, l]) {
    if (s === 0) { const v = Math.round(l * 255); return [v, v, v] }
    const q = l < 0.5 ? l * (1 + s) : l + s - l * s
    const p = 2 * l - q
    const f = (t) => {
        if (t < 0) t += 1
        if (t > 1) t -= 1
        if (t < 1 / 6) return p + (q - p) * 6 * t
        if (t < 1 / 2) return q
        if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6
        return p
    }
    return [f(h + 1 / 3), f(h), f(h - 1 / 3)].map((v) => Math.round(v * 255))
}

const toCss = (rgb, alpha = 1) => alpha < 1
    ? `rgba(${rgb[0]},${rgb[1]},${rgb[2]},${+alpha.toFixed(3)})`
    : '#' + rgb.map((v) => Math.max(0, Math.min(255, v)).toString(16).padStart(2, '0')).join('')

/** Farbelement (srgbClr, schemeClr …) als CSS-Farbe */
function colorOf(el, env, phClr = null) {
    if (!el) return null
    let rgb = null
    const val = attr(el, null, 'val') ?? el.getAttribute('val')
    switch (el.localName) {
        case 'srgbClr': rgb = hexToRgb(val || '000000'); break
        case 'sysClr': rgb = hexToRgb(el.getAttribute('lastClr') || (val === 'window' ? 'FFFFFF' : '000000')); break
        case 'prstClr': rgb = hexToRgb(PRESET_COLORS[val] || '000000'); break
        case 'scrgbClr': rgb = ['r', 'g', 'b'].map((k) => Math.round((num(el.getAttribute(k), 0) / 100000) * 255)); break
        case 'schemeClr': {
            if (val === 'phClr') { if (!phClr) return null; return phClr }
            const mapped = env.master.clrMap[val] || val
            rgb = hexToRgb(env.master.theme.colors[mapped] || (mapped === 'lt1' ? 'FFFFFF' : '000000'))
            break
        }
        default: return null
    }
    let alpha = 1
    for (const mod of kids(el)) {
        const v = num(mod.getAttribute('val'), 0) / 100000
        const hsl = () => rgbToHsl(rgb)
        switch (mod.localName) {
            case 'lumMod': { const c = hsl(); c[2] = Math.min(1, c[2] * v); rgb = hslToRgb(c); break }
            case 'lumOff': { const c = hsl(); c[2] = Math.max(0, Math.min(1, c[2] + v)); rgb = hslToRgb(c); break }
            case 'satMod': { const c = hsl(); c[1] = Math.min(1, c[1] * v); rgb = hslToRgb(c); break }
            case 'tint': rgb = rgb.map((c) => Math.round(c * v + 255 * (1 - v))); break
            case 'shade': rgb = rgb.map((c) => Math.round(c * v)); break
            case 'alpha': alpha = v; break
            default: break
        }
    }
    return toCss(rgb, alpha)
}

/** Füllung eines spPr/bgPr: undefined = nicht angegeben, null = keine, sonst CSS-Farbe */
function fillOf(parent, env, phClr = null) {
    if (!parent) return undefined
    for (const child of kids(parent)) {
        if (child.namespaceURI !== A) continue
        switch (child.localName) {
            case 'noFill': return null
            case 'solidFill': return colorOf(kids(child)[0], env, phClr) ?? undefined
            case 'gradFill': {
                const stop = kid(kid(child, A, 'gsLst'), A, 'gs')
                return colorOf(kids(stop)[0], env, phClr) ?? undefined
            }
            case 'pattFill': return colorOf(kids(kid(child, A, 'fgClr'))[0], env, phClr) ?? undefined
            default: break
        }
    }
    return undefined
}

// ── Dokument ─────────────────────────────────────────────────────────────

/**
 * PPTX-Datei laden.
 *
 * @param {Uint8Array} bytes
 * @returns {PptxDocument}
 */
export function loadPptx(bytes) {
    const pkg = openPackage(bytes)
    if (!pkg.has('[Content_Types].xml') || !pkg.has('_rels/.rels')) {
        throw new OfficeError('not_a_presentation', 'Keine PowerPoint-Datei')
    }
    return new PptxDocument(pkg)
}

export class PptxDocument extends SlidesDocument {
    constructor(pkg) {
        super(pkg, 'pptx')
        this._static = new Map()
        this._idx = []
        const rootRels = this._rels('_rels/.rels', '')
        const main = [...rootRels.values()].find((r) => r.type.endsWith('/officeDocument'))
        this.presPart = main?.target || 'ppt/presentation.xml'
        if (!pkg.has(this.presPart)) throw new OfficeError('not_a_presentation', 'Keine PowerPoint-Datei')
        try {
            this._buildModel()
        } catch (err) {
            if (err instanceof OfficeError) throw err
            throw new OfficeError('not_a_presentation', 'Präsentation nicht lesbar: ' + (err?.message || err))
        }
    }

    // ── Beziehungen ──────────────────────────────────────────────────────

    /** Beziehungen eines Teils (Name der .rels-Datei) als Map Id → Eintrag */
    _rels(relsPart, basePart = null) {
        const out = new Map()
        const text = this.pkg.readText(relsPart)
        if (text == null) return out
        const base = basePart ?? relsPart.replace(/_rels\/([^/]+)\.rels$/, '$1')
        for (const m of text.matchAll(/<Relationship\b[^>]*>/g)) {
            const tag = m[0]
            const get = (name) => {
                const x = new RegExp('\\b' + name + '="([^"]*)"').exec(tag)
                return x ? x[1].replace(/&amp;/g, '&').replace(/&quot;/g, '"') : null
            }
            const external = get('TargetMode') === 'External'
            const target = get('Target')
            out.set(get('Id'), {
                id: get('Id'), type: get('Type') || '', external, raw: target,
                target: external ? target : resolvePath(base, target),
            })
        }
        return out
    }

    _partRels(part) {
        return this._rels(relsName(part), part)
    }

    // ── Modell aufbauen ──────────────────────────────────────────────────

    _masterInfo(masterPart) {
        const key = 'm:' + masterPart
        if (this._static.has(key)) return this._static.get(key)
        const doc = this.xml(masterPart)
        const root = doc.documentElement
        const rels = this._partRels(masterPart)
        const themeRel = [...rels.values()].find((r) => r.type.endsWith('/theme'))
        const theme = { colors: {}, major: null, minor: null, lnWidths: [] }
        if (themeRel && this.pkg.has(themeRel.target)) {
            const t = parseXml(this.pkg.readText(themeRel.target))
            const clr = descendants(t.documentElement, A, 'clrScheme')[0]
            for (const c of kids(clr)) {
                const v = kids(c)[0]
                if (v) theme.colors[c.localName] = v.localName === 'sysClr' ? (v.getAttribute('lastClr') || 'FFFFFF') : (v.getAttribute('val') || '000000')
            }
            const major = descendants(t.documentElement, A, 'majorFont')[0]
            const minor = descendants(t.documentElement, A, 'minorFont')[0]
            theme.major = kid(major, A, 'latin')?.getAttribute('typeface') || null
            theme.minor = kid(minor, A, 'latin')?.getAttribute('typeface') || null
            const lnLst = descendants(t.documentElement, A, 'lnStyleLst')[0]
            theme.lnWidths = kids(lnLst, A, 'ln').map((l) => num(l.getAttribute('w'), 12700) / EMU)
        }
        const clrMapEl = kid(root, P, 'clrMap')
        const clrMap = {}
        if (clrMapEl) for (const a of Array.from(clrMapEl.attributes)) clrMap[a.name] = a.value
        const txStyles = kid(root, P, 'txStyles')
        const info = {
            part: masterPart, doc, rels, theme, clrMap,
            tree: kid(kid(root, P, 'cSld'), P, 'spTree'),
            styles: {
                titleStyle: kid(txStyles, P, 'titleStyle'),
                bodyStyle: kid(txStyles, P, 'bodyStyle'),
                otherStyle: kid(txStyles, P, 'otherStyle'),
            },
        }
        this._static.set(key, info)
        return info
    }

    _layoutInfo(layoutPart) {
        const key = 'l:' + layoutPart
        if (this._static.has(key)) return this._static.get(key)
        const doc = this.xml(layoutPart)
        const rels = this._partRels(layoutPart)
        const masterRel = [...rels.values()].find((r) => r.type.endsWith('/slideMaster'))
        const info = {
            part: layoutPart, doc, rels, masterPart: masterRel?.target || null,
            tree: kid(kid(doc.documentElement, P, 'cSld'), P, 'spTree'),
            name: kid(doc.documentElement, P, 'cSld')?.getAttribute('name') || '',
            showMasterSp: doc.documentElement.getAttribute('showMasterSp') !== '0',
        }
        this._static.set(key, info)
        return info
    }

    _buildModel() {
        const pres = this.xml(this.presPart)
        const root = pres.documentElement
        if (root.localName !== 'presentation' || root.namespaceURI !== P) {
            throw new OfficeError('not_a_presentation', 'Keine PowerPoint-Datei')
        }
        const size = kid(root, P, 'sldSz')
        this.width = (num(size?.getAttribute('cx'), 9144000)) / EMU
        this.height = (num(size?.getAttribute('cy'), 6858000)) / EMU
        const presRels = this._partRels(this.presPart)
        const defaultTextStyle = kid(root, P, 'defaultTextStyle')
        const counts = {}
        const bump = (key, n = 1) => { counts[key] = (counts[key] || 0) + n }
        const slides = []
        this._idx = []
        const listEl = kid(root, P, 'sldIdLst')
        const ids = kids(listEl, P, 'sldId')
        let notes = 0
        let comments = 0
        for (let i = 0; i < ids.length; i++) {
            const rel = presRels.get(ids[i].getAttributeNS(R, 'id'))
            if (!rel || !this.pkg.has(rel.target)) continue
            const slide = this._buildSlide(slides.length, rel.target, defaultTextStyle, bump)
            slides.push(slide.model)
            this._idx.push(slide.idx)
            if (slide.notes) notes++
            if (slide.comments) comments++
        }
        this.slides = slides
        const warnings = []
        const add = (code, count) => { if (count) warnings.push({ code, count }) }
        add('charts', counts.charts)
        add('smartart', counts.smartart)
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
        if (this.pkg.has('ppt/vbaProject.bin')) warnings.push({ code: 'macros' })
        this.warnings = warnings
    }

    _buildSlide(index, part, defaultTextStyle, bump) {
        const doc = this.xml(part)
        const root = doc.documentElement
        const rels = this._partRels(part)
        const layoutRel = [...rels.values()].find((r) => r.type.endsWith('/slideLayout'))
        const layout = layoutRel && this.pkg.has(layoutRel.target) ? this._layoutInfo(layoutRel.target) : null
        const master = layout?.masterPart && this.pkg.has(layout.masterPart)
            ? this._masterInfo(layout.masterPart)
            : this._anyMaster()
        const env = {
            kind: 'slide', part, rels, master, layout, defaultTextStyle, slideNo: index + 1, bump,
        }
        const cSld = kid(root, P, 'cSld')
        const tree = kid(cSld, P, 'spTree')
        const els = []
        const shapes = []
        const top = { dx: 0, dy: 0, kx: 1 / EMU, ky: 1 / EMU }
        this._readTree(tree, env, top, (shape, el) => { shape.id = shapes.length; shapes.push(shape); els.push(el) })
        // Hintergrund: Folie → Layout → Master
        const bg = this._background(root, env)
            || (layout && this._background(layout.doc.documentElement, { ...env, kind: 'layout', part: layout.part, rels: layout.rels }))
            || this._background(master.doc.documentElement, { ...env, kind: 'master', part: master.part, rels: master.rels })
        // Zeichnungen von Layout und Master (nur zum Anzeigen)
        const back = []
        const hideAll = root.getAttribute('showMasterSp') === '0'
        if (!hideAll) {
            if (!layout || layout.showMasterSp) back.push(...this._backShapes(master, 'master'))
            if (layout) back.push(...this._backShapes(layout, 'layout', master))
        }
        if (kid(root, P, 'timing')) bump('animations')
        const transition = kid(root, P, 'transition') || descendants(root, P, 'transition')[0]
        if (transition) bump('transitions')
        const notesRel = [...rels.values()].find((r) => r.type.endsWith('/notesSlide'))
        const commentRel = [...rels.values()].find((r) => /\/comments$/i.test(r.type))
        return {
            model: {
                index, name: cSld?.getAttribute('name') || '', part,
                layoutName: layout?.name || '', background: bg || null, shapes, back,
            },
            idx: { tree, els, env },
            notes: !!notesRel,
            comments: !!commentRel,
        }
    }

    _anyMaster() {
        const rel = [...this._partRels(this.presPart).values()].find((r) => r.type.endsWith('/slideMaster'))
        if (!rel) throw new OfficeError('not_a_presentation', 'Folienmaster fehlt')
        return this._masterInfo(rel.target)
    }

    _backShapes(info, kind, master = null) {
        const key = 'back:' + info.part
        if (this._static.has(key)) return this._static.get(key)
        const env = {
            kind, part: info.part, rels: info.rels, master: master || info, layout: kind === 'layout' ? info : null,
            defaultTextStyle: null, slideNo: 0, bump: () => {}, back: true,
        }
        const out = []
        this._readTree(info.tree, env, { dx: 0, dy: 0, kx: 1 / EMU, ky: 1 / EMU }, (shape) => {
            if (!shape.ph) { shape.readonly = true; out.push(shape) }
        })
        this._static.set(key, out)
        return out
    }

    _background(root, env) {
        const bg = kid(kid(root, P, 'cSld'), P, 'bg')
        if (!bg) return null
        const pr = kid(bg, P, 'bgPr')
        if (pr) {
            const blip = kid(pr, A, 'blipFill')
            if (blip) {
                const image = this._imageOf(kid(blip, A, 'blip'), env)
                if (image) return { image }
            }
            const fill = fillOf(pr, env)
            if (fill) return { color: fill }
            return null
        }
        const ref = kid(bg, P, 'bgRef')
        if (ref) {
            const color = colorOf(kids(ref)[0], env)
            if (color) return { color }
        }
        return null
    }

    _imageOf(blip, env) {
        const rid = blip?.getAttributeNS(R, 'embed')
        const rel = rid && env.rels.get(rid)
        if (!rel || rel.external || !this.pkg.has(rel.target)) return null
        const mime = mimeOf(rel.target)
        if (!mime) return null
        const bytes = this.pkg.read(rel.target)
        return { key: rel.target, mime, bytes }
    }

    // ── Formen lesen ─────────────────────────────────────────────────────

    _readTree(tree, env, tf, emit, depth = 0) {
        for (const el of kids(tree)) {
            if (el.namespaceURI !== P && el.localName !== 'AlternateContent') continue
            const shape = this._readShape(el, env, tf, depth)
            if (shape) emit(shape, el)
        }
    }

    _xfrm(holder) {
        if (!holder) return null
        return this._parseXfrm(kid(holder, A, 'xfrm') || kid(holder, P, 'xfrm'))
    }

    _parseXfrm(xf) {
        if (!xf) return null
        const off = kid(xf, A, 'off')
        const ext = kid(xf, A, 'ext')
        if (!off || !ext) return null
        const chOff = kid(xf, A, 'chOff')
        const chExt = kid(xf, A, 'chExt')
        return {
            x: num(off.getAttribute('x'), 0), y: num(off.getAttribute('y'), 0),
            w: num(ext.getAttribute('cx'), 0), h: num(ext.getAttribute('cy'), 0),
            rot: num(xf.getAttribute('rot'), 0) / 60000,
            flipH: flag(xf.getAttribute('flipH')), flipV: flag(xf.getAttribute('flipV')),
            chOff: chOff ? { x: num(chOff.getAttribute('x'), 0), y: num(chOff.getAttribute('y'), 0) } : null,
            chExt: chExt ? { w: num(chExt.getAttribute('cx'), 0), h: num(chExt.getAttribute('cy'), 0) } : null,
        }
    }

    _holder(el) {
        switch (el.localName) {
            case 'grpSp': return kid(el, P, 'grpSpPr')
            case 'graphicFrame': return el
            default: return kid(el, P, 'spPr')
        }
    }

    _phOf(el) {
        const ph = kid(kid(kid(el, P, 'nvSpPr') || kid(el, P, 'nvPicPr'), P, 'nvPr'), P, 'ph')
        if (!ph) return null
        return { type: ph.getAttribute('type') || null, idx: num(ph.getAttribute('idx'), null) }
    }

    _phChain(env, ph) {
        const norm = (t) => (t === 'ctrTitle' || t === 'title') ? 'title'
            : (t == null || t === 'body' || t === 'subTitle' || t === 'obj') ? 'body' : t
        const find = (tree, wanted, byIdx) => {
            if (!tree) return null
            const list = kids(tree, P, 'sp')
            if (byIdx && wanted.idx != null) {
                for (const sp of list) {
                    const p = this._phOf(sp)
                    if (p && p.idx === wanted.idx) return sp
                }
            }
            for (const sp of list) {
                const p = this._phOf(sp)
                if (p && norm(p.type) === norm(wanted.type)) return sp
            }
            return null
        }
        let layout = null
        let master = null
        if (env.kind === 'slide') {
            layout = find(env.layout?.tree, ph, true)
            const lph = layout ? this._phOf(layout) : null
            master = find(env.master.tree, { type: lph?.type ?? ph.type, idx: null }, false)
        } else if (env.kind === 'layout') {
            master = find(env.master.tree, ph, false)
        }
        return { layout, master }
    }

    _readShape(el, env, tf, depth) {
        switch (el.localName) {
            case 'sp': return this._readSp(el, env, tf, false)
            case 'cxnSp': return this._readSp(el, env, tf, true)
            case 'pic': return this._readPic(el, env, tf)
            case 'grpSp': return this._readGroup(el, env, tf, depth)
            case 'graphicFrame': return this._readFrame(el, env, tf)
            case 'AlternateContent': {
                const xf = descendants(el, A, 'xfrm')[0] || descendants(el, P, 'xfrm')[0]
                if (!xf) return null
                const fake = this._parseXfrm(xf)
                if (!fake) return null
                env.bump('media')
                return this._base(el, env, tf, fake, 'placeholder', { label: 'media', movable: false })
            }
            default: return null
        }
    }

    _base(el, env, tf, xf, kind, extra = {}) {
        const c = descendants(el, P, 'cNvPr')[0]
        return {
            id: -1, kind, name: c?.getAttribute('name') || '',
            x: xf.x * tf.kx + tf.dx, y: xf.y * tf.ky + tf.dy, w: xf.w * tf.kx, h: xf.h * tf.ky,
            rot: xf.rot || 0, flipH: !!xf.flipH, flipV: !!xf.flipV,
            inherited: false, readonly: false, ph: null,
            ...extra,
        }
    }

    _stroke(spPr, el, env, chain) {
        let ln = kid(spPr, A, 'ln')
        if (!ln) for (const sp of [chain.layout, chain.master]) { const l = kid(kid(sp, P, 'spPr'), A, 'ln'); if (l) { ln = l; break } }
        const style = kid(el, P, 'style')
        const lnRef = kid(style, A, 'lnRef')
        const refIdx = num(lnRef?.getAttribute('idx'), 0)
        let color
        let width = null
        if (ln) {
            if (kid(ln, A, 'noFill')) return null
            color = fillOf(ln, env, colorOf(kids(lnRef)[0], env))
            width = num(ln.getAttribute('w'), null)
            width = width == null ? null : width / EMU
        }
        if (color === undefined && refIdx > 0) color = colorOf(kids(lnRef)[0], env)
        if (!color) return null
        if (width == null) width = env.master.theme.lnWidths[refIdx - 1] ?? 1
        const dash = kid(ln, A, 'prstDash')?.getAttribute('val') || 'solid'
        return { color, width, dash }
    }

    _readSp(el, env, tf, connector) {
        const ph = this._phOf(el)
        if (ph && env.back) return null
        const chain = ph ? this._phChain(env, ph) : { layout: null, master: null }
        const spPr = kid(el, P, 'spPr')
        let xf = this._xfrm(spPr)
        let inherited = false
        if (!xf && ph) {
            xf = this._xfrm(kid(chain.layout, P, 'spPr')) || this._xfrm(kid(chain.master, P, 'spPr'))
            inherited = !!xf
        }
        if (!xf) return null
        const prst = kid(spPr, A, 'prstGeom')?.getAttribute('prst') || (kid(spPr, A, 'custGeom') ? 'cust' : 'rect')
        let geom = 'rect'
        if (prst === 'ellipse') geom = 'ellipse'
        else if (prst === 'roundRect') geom = 'roundRect'
        else if (prst === 'line' || prst === 'straightConnector1' || connector) geom = 'line'
        else if (prst !== 'rect') env.bump('simplified')
        const style = kid(el, P, 'style')
        const fillRef = kid(style, A, 'fillRef')
        const refColor = colorOf(kids(fillRef)[0], env)
        let fill = fillOf(spPr, env, refColor)
        if (fill === undefined && ph) fill = fillOf(kid(chain.layout, P, 'spPr'), env) ?? fillOf(kid(chain.master, P, 'spPr'), env)
        if (fill === undefined) fill = num(fillRef?.getAttribute('idx'), 0) > 0 ? refColor : null
        const stroke = this._stroke(spPr, el, env, chain)
        const txBody = kid(el, P, 'txBody')
        const shape = this._base(el, env, tf, xf, txBody && geom !== 'line' ? 'text' : 'shape', {
            geom, fill: geom === 'line' ? null : fill, stroke, inherited, ph: ph ? (ph.type || 'body') : null,
        })
        if (shape.kind === 'text') this._readText(shape, txBody, el, env, chain, ph)
        return shape
    }

    _bodyAttrs(txBody, chain) {
        const merged = {}
        for (const body of [kid(chain.master, P, 'txBody'), kid(chain.layout, P, 'txBody'), txBody]) {
            const pr = kid(body, A, 'bodyPr')
            if (pr) for (const a of Array.from(pr.attributes)) merged[a.name] = a.value
        }
        const own = kid(txBody, A, 'bodyPr')
        const fit = kid(own, A, 'normAutofit')
        return { merged, fontScale: fit ? num(fit.getAttribute('fontScale'), 100000) / 100000 : 1 }
    }

    _readText(shape, txBody, el, env, chain, ph) {
        const { merged, fontScale } = this._bodyAttrs(txBody, chain)
        const inset = (name, dflt) => num(merged[name], dflt) / EMU
        shape.anchor = merged.anchor === 'ctr' ? 'ctr' : merged.anchor === 'b' ? 'b' : 't'
        shape.insets = { l: inset('lIns', 91440), t: inset('tIns', 45720), r: inset('rIns', 91440), b: inset('bIns', 45720) }
        shape.wrap = merged.wrap !== 'none'
        shape.vertical = merged.vert && merged.vert !== 'horz' ? merged.vert : null
        shape.paragraphs = this._readParagraphs(txBody, el, env, chain, ph, fontScale)
        shape.editable = !env.back
    }

    _levelProps(chain, el, env, ph, lvl) {
        const name = 'lvl' + (lvl + 1) + 'pPr'
        const out = []
        const push = (styleEl) => { const l = kid(styleEl, A, name); if (l) out.push(l) }
        push(env.defaultTextStyle)
        if (ph) {
            const t = ph.type || chain.layout && this._phOf(chain.layout)?.type
            const group = (t === 'title' || t === 'ctrTitle') ? 'titleStyle'
                : (t === 'dt' || t === 'ftr' || t === 'sldNum') ? 'otherStyle' : 'bodyStyle'
            push(env.master.styles[group])
        }
        push(kid(kid(chain.master, P, 'txBody'), A, 'lstStyle'))
        push(kid(kid(chain.layout, P, 'txBody'), A, 'lstStyle'))
        push(kid(kid(el, P, 'txBody'), A, 'lstStyle'))
        return out
    }

    _mergeLevel(list) {
        const out = {
            algn: null, marL: null, indent: null, lnSpc: null, spcBef: null, spcAft: null,
            bu: null, buFont: null, buClr: null, rprs: [],
        }
        const spc = (node) => {
            const pct = kid(node, A, 'spcPct')
            if (pct) return { pct: num(pct.getAttribute('val'), 0) / 100000 }
            const pts = kid(node, A, 'spcPts')
            if (pts) return { pt: num(pts.getAttribute('val'), 0) / 100 }
            return null
        }
        for (const l of list) {
            if (l.getAttribute('algn')) out.algn = l.getAttribute('algn')
            if (l.getAttribute('marL') != null && l.hasAttribute('marL')) out.marL = num(l.getAttribute('marL'), 0)
            if (l.hasAttribute('indent')) out.indent = num(l.getAttribute('indent'), 0)
            for (const c of kids(l, A)) {
                switch (c.localName) {
                    case 'lnSpc': out.lnSpc = spc(c) || out.lnSpc; break
                    case 'spcBef': out.spcBef = spc(c) || out.spcBef; break
                    case 'spcAft': out.spcAft = spc(c) || out.spcAft; break
                    case 'buNone': out.bu = { t: 'none' }; break
                    case 'buChar': out.bu = { t: 'char', c: c.getAttribute('char') || '•' }; break
                    case 'buAutoNum': out.bu = { t: 'auto', type: c.getAttribute('type') || 'arabicPeriod', start: num(c.getAttribute('startAt'), 1) }; break
                    case 'buFont': out.buFont = c.getAttribute('typeface'); break
                    case 'buClr': out.buClr = kids(c)[0]; break
                    case 'defRPr': out.rprs.push(c); break
                    default: break
                }
            }
        }
        return out
    }

    _defaultColor(env) {
        const mapped = env.master.clrMap.tx1 || 'dk1'
        return '#' + (env.master.theme.colors[mapped] || '000000')
    }

    _runProps(rprs, env, fontScale) {
        const out = { size: null, bold: false, italic: false, underline: false, color: null, font: null, baseline: 0 }
        let colorEl = null
        for (const r of rprs) {
            if (!r) continue
            if (r.hasAttribute('sz')) out.size = num(r.getAttribute('sz'), 1800) / 100
            if (r.hasAttribute('b')) out.bold = flag(r.getAttribute('b'))
            if (r.hasAttribute('i')) out.italic = flag(r.getAttribute('i'))
            if (r.hasAttribute('u')) out.underline = r.getAttribute('u') !== 'none'
            if (r.hasAttribute('baseline')) out.baseline = num(r.getAttribute('baseline'), 0)
            const fill = kid(r, A, 'solidFill')
            if (fill) colorEl = kids(fill)[0]
            const latin = kid(r, A, 'latin')
            if (latin?.getAttribute('typeface')) out.font = latin.getAttribute('typeface')
        }
        out.color = colorOf(colorEl, env) || this._defaultColor(env)
        if (out.font === '+mj-lt') out.font = env.master.theme.major
        else if (out.font === '+mn-lt') out.font = env.master.theme.minor
        else if (out.font && out.font.startsWith('+')) out.font = env.master.theme.minor
        if (out.size != null) out.size = Math.round(out.size * fontScale * 100) / 100
        return out
    }

    _readParagraphs(txBody, el, env, chain, ph, fontScale) {
        const result = []
        const counters = []
        for (const p of kids(txBody, A, 'p')) {
            const pPr = kid(p, A, 'pPr')
            const lvl = Math.max(0, Math.min(8, num(pPr?.getAttribute('lvl'), 0)))
            const levels = this._levelProps(chain, el, env, ph, lvl)
            const props = this._mergeLevel([...levels, ...(pPr ? [pPr] : [])])
            const end = kid(p, A, 'endParaRPr')
            const runs = []
            let text = ''
            for (const child of kids(p, A)) {
                const name = child.localName
                if (name === 'r' || name === 'fld') {
                    const rPr = kid(child, A, 'rPr')
                    const rp = this._runProps([...props.rprs, rPr], env, fontScale)
                    let t = kid(child, A, 't')?.textContent || ''
                    if (name === 'fld') {
                        const type = child.getAttribute('type') || ''
                        if (/^slidenum/i.test(type) && env.slideNo) t = String(env.slideNo)
                        runs.push({ type: 'field', text: t, len: 1, ...rp })
                        text += FIELD_CHAR
                    } else {
                        runs.push({ type: 'text', text: t, len: t.length, ...rp })
                        text += t
                    }
                } else if (name === 'br') {
                    const rp = this._runProps([...props.rprs, kid(child, A, 'rPr')], env, fontScale)
                    runs.push({ type: 'br', text: '\n', len: 1, ...rp })
                    text += BREAK_CHAR
                }
            }
            const endProps = this._runProps([...props.rprs, end], env, fontScale)
            const size = endProps.size ?? runs.find((r) => r.size)?.size ?? 18
            // Aufzählung
            let bullet = null
            const bu = props.bu
            if (bu && bu.t !== 'none' && text.length) {
                if (bu.t === 'char') {
                    const f = props.buFont || ''
                    let c = bu.c
                    if (/wingdings|symbol/i.test(f)) c = ({ '§': '▪', 'Ø': '➢', 'ü': '✓', 'v': '❖', 'q': '❑' })[c] || '•'
                    bullet = c
                } else {
                    counters.length = lvl + 1
                    counters[lvl] = (counters[lvl] || 0) + 1
                    bullet = autoNumber(counters[lvl] + (bu.start || 1) - 1, bu.type)
                }
            }
            if (bullet == null || bu.t !== 'auto') counters.length = Math.min(counters.length, lvl)
            result.push({
                id: result.length, level: lvl, align: props.algn || 'l',
                marL: (props.marL ?? 0) / EMU, indent: (props.indent ?? 0) / EMU, bullet,
                bulletColor: props.buClr ? colorOf(props.buClr, env) : null,
                lineHeight: props.lnSpc?.pct ?? null, lineHeightPt: props.lnSpc?.pt ?? null,
                spaceBefore: props.spcBef ? (props.spcBef.pt ?? props.spcBef.pct * size) : 0,
                spaceAfter: props.spcAft ? (props.spcAft.pt ?? props.spcAft.pct * size) : 0,
                size, color: endProps.color, font: endProps.font,
                runs, text,
            })
        }
        return result
    }

    _readPic(el, env, tf) {
        const spPr = kid(el, P, 'spPr')
        const ph = this._phOf(el)
        let xf = this._xfrm(spPr)
        let inherited = false
        if (!xf && ph) {
            const chain = this._phChain(env, ph)
            xf = this._xfrm(kid(chain.layout, P, 'spPr')) || this._xfrm(kid(chain.master, P, 'spPr'))
            inherited = !!xf
        }
        if (!xf) return null
        const blipFill = kid(el, P, 'blipFill')
        const blip = kid(blipFill, A, 'blip')
        const nvPr = kid(kid(el, P, 'nvPicPr'), P, 'nvPr')
        const isMedia = !!(kid(nvPr, A, 'videoFile') || kid(nvPr, A, 'audioFile') || kid(nvPr, A, 'wavAudioFile') || descendants(nvPr || el, 'http://schemas.microsoft.com/office/powerpoint/2010/main', 'media')[0])
        if (isMedia) env.bump('media')
        const image = this._imageOf(blip, env)
        if (!image) {
            env.bump('unsupported')
            return this._base(el, env, tf, xf, 'placeholder', { label: 'image', inherited })
        }
        const src = kid(blipFill, A, 'srcRect')
        const crop = src ? {
            l: num(src.getAttribute('l'), 0) / 100000, t: num(src.getAttribute('t'), 0) / 100000,
            r: num(src.getAttribute('r'), 0) / 100000, b: num(src.getAttribute('b'), 0) / 100000,
        } : null
        return this._base(el, env, tf, xf, 'image', { image, crop, inherited, media: isMedia, stroke: this._stroke(spPr, el, env, { layout: null, master: null }) })
    }

    _readGroup(el, env, tf, depth) {
        const xf = this._xfrm(kid(el, P, 'grpSpPr'))
        if (!xf) return null
        env.bump('groups')
        const shape = this._base(el, env, tf, xf, 'group', { children: [] })
        const ch = xf.chOff && xf.chExt && xf.chExt.w && xf.chExt.h ? xf : null
        const kx = ch ? shape.w / ch.chExt.w : tf.kx
        const ky = ch ? shape.h / ch.chExt.h : tf.ky
        const child = ch
            ? { kx, ky, dx: shape.x - ch.chOff.x * kx, dy: shape.y - ch.chOff.y * ky }
            : tf
        if (depth < 6) {
            this._readTree(el, env, child, (s) => { s.readonly = true; shape.children.push(s) }, depth + 1)
        }
        return shape
    }

    _readFrame(el, env, tf) {
        const xf = this._xfrm(el)
        if (!xf) return null
        const data = kid(kid(el, A, 'graphic'), A, 'graphicData')
        const uri = data?.getAttribute('uri') || ''
        if (/\/chart$/.test(uri)) { env.bump('charts'); return this._base(el, env, tf, xf, 'placeholder', { label: 'chart' }) }
        if (/\/diagram$/.test(uri)) { env.bump('smartart'); return this._base(el, env, tf, xf, 'placeholder', { label: 'smartart' }) }
        if (/\/ole$/.test(uri) || descendants(data || el, P, 'oleObj').length) { env.bump('ole'); return this._base(el, env, tf, xf, 'placeholder', { label: 'ole' }) }
        if (/\/table$/.test(uri)) {
            env.bump('tables')
            const tbl = kid(data, A, 'tbl')
            const grid = kids(kid(tbl, A, 'tblGrid'), A, 'gridCol').map((c) => num(c.getAttribute('w'), 0) * tf.kx)
            const rows = []
            const heights = []
            for (const tr of kids(tbl, A, 'tr')) {
                heights.push(num(tr.getAttribute('h'), 0) * tf.ky)
                rows.push(kids(tr, A, 'tc').map((tc) => {
                    const fill = fillOf(kid(tc, A, 'tcPr'), env)
                    const text = kids(kid(tc, A, 'txBody'), A, 'p').map((p) => kids(p, A).map((c) => c.localName === 'br' ? '\n' : (kid(c, A, 't')?.textContent || '')).join('')).join('\n')
                    return { text, fill: fill || null }
                }))
            }
            return this._base(el, env, tf, xf, 'table', { rows, cols: grid, rowHeights: heights, readonly: true })
        }
        env.bump('unsupported')
        return this._base(el, env, tf, xf, 'placeholder', { label: 'object' })
    }

    // ── Layouts ──────────────────────────────────────────────────────────

    /** Vorhandene Folienlayouts: { key, name } */
    listLayouts() {
        const master = this._anyMaster()
        const out = []
        const idLst = kid(master.doc.documentElement, P, 'sldLayoutIdLst')
        for (const id of kids(idLst, P, 'sldLayoutId')) {
            const rel = master.rels.get(id.getAttributeNS(R, 'id'))
            if (rel && this.pkg.has(rel.target)) out.push({ key: rel.target, name: this._layoutInfo(rel.target).name })
        }
        return out
    }

    // ── Operationen: Text ────────────────────────────────────────────────

    _shapeEl(slide, shape) {
        const el = this._idx[slide]?.els[shape]
        if (!el) throw new OfficeError('shape_not_found', 'Form nicht gefunden')
        return el
    }

    _slidePart(slide) {
        const part = this.slides[slide]?.part
        if (!part) throw new OfficeError('slide_not_found', 'Folie nicht gefunden')
        return part
    }

    _leaves(p) {
        const out = []
        for (const child of kids(p, A)) {
            const name = child.localName
            if (name === 'r') { const t = kid(child, A, 't'); const text = t?.textContent || ''; out.push({ el: child, type: 'r', text, len: text.length, t }) }
            else if (name === 'br') out.push({ el: child, type: 'br', text: BREAK_CHAR, len: 1 })
            else if (name === 'fld') out.push({ el: child, type: 'fld', text: FIELD_CHAR, len: 1 })
        }
        return out
    }

    _adapter() {
        return {
            paras: (txBody) => kids(txBody, A, 'p'),
            text: (p) => this._leaves(p).map((l) => l.text).join(''),
            setText: (p, text) => this._setParaText(p, text),
            clone: (p) => p.cloneNode(true),
            blank: (txBody) => {
                const doc = txBody.ownerDocument
                return mk(doc, 'a:p', {}, mk(doc, 'a:endParaRPr', { lang: 'de-DE' }))
            },
            remove: (p) => p.parentNode.removeChild(p),
            append: (txBody, p) => txBody.appendChild(p),
        }
    }

    _applyParagraphs(slide, shape, items) {
        const sp = this._shapeEl(slide, shape)
        const txBody = kid(sp, P, 'txBody')
        if (!txBody) throw new OfficeError('shape_not_found', 'Kein Textfeld')
        const part = this._slidePart(slide)
        const changed = applyParagraphItems(this._adapter(), txBody, items)
        if (changed) this.touch(part)
        return changed
    }

    /** Text eines Absatzes setzen; die Eigenschaften der unveränderten Läufe bleiben */
    _setParaText(p, newText) {
        const doc = p.ownerDocument
        const leaves = this._leaves(p)
        const old = leaves.map((l) => l.text).join('')
        const { start, endA, endB } = diffRange(old, newText)
        const ins = newText.slice(start, endB).split(FIELD_CHAR).join('')
        let pos = 0
        const ranges = leaves.map((l) => { const r = { l, lo: pos, hi: pos + l.len, deleted: 0 }; pos += l.len; return r })
        // Einfügeziel: der Lauf, in dem (oder direkt hinter dem) die Änderung beginnt
        let anchor = ranges.find((r) => r.l.type === 'r' && r.lo < start && start <= r.hi)
            || ranges.find((r) => r.l.type === 'r' && r.lo === start)
        if (!anchor) for (const r of ranges) if (r.l.type === 'r' && r.hi <= start) anchor = r
        if (!anchor) anchor = ranges.find((r) => r.l.type === 'r') || null

        // Löschen
        for (const r of ranges) {
            const from = Math.max(start, r.lo)
            const to = Math.min(endA, r.hi)
            if (to <= from) continue
            if (r.l.type === 'r') {
                r.l.text = r.l.text.slice(0, from - r.lo) + r.l.text.slice(to - r.lo)
                r.deleted = to - from
            } else {
                r.remove = true
            }
        }
        // Einfügen
        let insertedInto = null
        if (ins && anchor) {
            const ensureT = (run) => {
                let t = kid(run, A, 't')
                if (!t) { t = mk(doc, 'a:t'); run.appendChild(t) }
                return t
            }
            const at = Math.max(0, Math.min(anchor.l.text.length, start - anchor.lo))
            const pre = anchor.l.text.slice(0, at)
            const post = anchor.l.text.slice(at)
            const segments = ins.split(BREAK_CHAR)
            ensureT(anchor.l.el)
            let ref = anchor.l.el
            if (segments.length === 1) {
                anchor.l.text = pre + ins + post
            } else {
                anchor.l.text = pre + segments[0]
                for (let i = 1; i < segments.length; i++) {
                    const rPr = kid(anchor.l.el, A, 'rPr')
                    const br = mk(doc, 'a:br', {}, rPr ? rPr.cloneNode(true) : null)
                    const run = anchor.l.el.cloneNode(true)
                    setText(ensureT(run), segments[i] + (i === segments.length - 1 ? post : ''))
                    ref.parentNode.insertBefore(br, ref.nextSibling)
                    br.parentNode.insertBefore(run, br.nextSibling)
                    ref = run
                }
            }
            insertedInto = anchor
        } else if (ins) {
            // Absatz ohne Lauf: Lauf aus dem Absatzende-Format anlegen
            const end = kid(p, A, 'endParaRPr')
            const rPr = mk(doc, 'a:rPr', { lang: 'de-DE' })
            if (end) {
                rPr.removeAttribute('lang')
                for (const a of Array.from(end.attributes)) rPr.setAttribute(a.name, a.value)
                for (const c of kids(end)) rPr.appendChild(c.cloneNode(true))
            }
            // An die Stelle der Änderung setzen: vor das erste Stück dahinter, sonst ans Ende
            const next = ranges.find((r) => r.lo >= start && !r.remove)
            const put = (node) => {
                if (next) next.l.el.parentNode.insertBefore(node, next.l.el)
                else if (end) p.insertBefore(node, end)
                else p.appendChild(node)
            }
            ins.split(BREAK_CHAR).forEach((text, i) => {
                if (i > 0) put(mk(doc, 'a:br', {}, rPr.cloneNode(true)))
                const t = mk(doc, 'a:t')
                setText(t, text)
                put(mk(doc, 'a:r', {}, rPr.cloneNode(true), t))
            })
        }
        // Geänderte Läufe zurückschreiben, leere entfernen (ihr Format bleibt als Absatzende)
        for (const r of ranges) {
            if (r.remove) { r.l.el.parentNode.removeChild(r.l.el); continue }
            if (r.l.type !== 'r') continue
            if (r.l.text === '' && r !== insertedInto) {
                if (r.deleted) { this._keepFormatAsEnd(p, r.l.el); r.l.el.parentNode.removeChild(r.l.el) }
                continue
            }
            if (r.deleted || r === insertedInto) {
                const t = kid(r.l.el, A, 't')
                if (t) setText(t, r.l.text)
            }
        }
    }

    _keepFormatAsEnd(p, runEl) {
        if (kid(p, A, 'endParaRPr')) return
        const rPr = kid(runEl, A, 'rPr')
        if (!rPr) return
        const end = mk(p.ownerDocument, 'a:endParaRPr')
        for (const a of Array.from(rPr.attributes)) end.setAttribute(a.name, a.value)
        for (const c of kids(rPr)) end.appendChild(c.cloneNode(true))
        p.appendChild(end)
    }

    _setFormat(slide, shape, paraIndex, start, end, prop, value) {
        if (end <= start) return false
        const sp = this._shapeEl(slide, shape)
        const p = kids(kid(sp, P, 'txBody'), A, 'p')[paraIndex]
        if (!p) throw new OfficeError('shape_not_found', 'Absatz nicht gefunden')
        const doc = p.ownerDocument
        let pos = 0
        let changed = false
        for (const leaf of this._leaves(p)) {
            const lo = pos
            const hi = pos + leaf.len
            pos = hi
            if (leaf.type !== 'r' || leaf.len === 0 || hi <= start || lo >= end) continue
            const from = Math.max(start, lo) - lo
            const to = Math.min(end, hi) - lo
            let target = leaf.el
            if (from > 0 || to < leaf.len) {
                // Lauf an den Bereichsgrenzen teilen; Eigenschaften werden mitkopiert
                const text = leaf.text
                const parts = [text.slice(0, from), text.slice(from, to), text.slice(to)].filter((t) => t !== '')
                const insideIndex = from > 0 ? 1 : 0
                let ref = leaf.el
                const made = [leaf.el]
                setText(kid(leaf.el, A, 't'), parts[0])
                for (let i = 1; i < parts.length; i++) {
                    const copy = leaf.el.cloneNode(true)
                    setText(kid(copy, A, 't'), parts[i])
                    ref.parentNode.insertBefore(copy, ref.nextSibling)
                    ref = copy
                    made.push(copy)
                }
                target = made[insideIndex]
            }
            let rPr = kid(target, A, 'rPr')
            if (!rPr) { rPr = mk(doc, 'a:rPr', { lang: 'de-DE' }); target.insertBefore(rPr, target.firstChild) }
            if (prop === 'bold') rPr.setAttribute('b', value ? '1' : '0')
            else if (prop === 'italic') rPr.setAttribute('i', value ? '1' : '0')
            else if (prop === 'underline') rPr.setAttribute('u', value ? 'sng' : 'none')
            changed = true
        }
        if (changed) this.touch(this._slidePart(slide))
        return changed
    }

    // ── Operationen: Formen ──────────────────────────────────────────────

    _moveShape(slide, shape, rect) {
        const el = this._shapeEl(slide, shape)
        const current = this.slides[slide].shapes[shape]
        if (current.movable === false) throw new OfficeError('not_movable', 'Diese Form lässt sich nicht verschieben')
        const next = { x: current.x, y: current.y, w: current.w, h: current.h, ...rect }
        const doc = el.ownerDocument
        let holder
        let xfrm
        if (el.localName === 'graphicFrame') {
            xfrm = kid(el, P, 'xfrm')
            if (!xfrm) {
                xfrm = mk(doc, 'p:xfrm')
                const graphic = kid(el, A, 'graphic')
                el.insertBefore(xfrm, graphic)
            }
        } else {
            holder = this._holder(el)
            if (!holder) throw new OfficeError('shape_not_found', 'Form ohne Eigenschaften')
            xfrm = kid(holder, A, 'xfrm')
            if (!xfrm) { xfrm = mk(doc, 'a:xfrm'); holder.insertBefore(xfrm, holder.firstChild) }
        }
        // Gruppen: Lage in Folienkoordinaten; die Kinder folgen über chOff/chExt
        let off = kid(xfrm, A, 'off')
        let ext = kid(xfrm, A, 'ext')
        if (!off) { off = mk(doc, 'a:off'); xfrm.insertBefore(off, xfrm.firstChild) }
        if (!ext) { ext = mk(doc, 'a:ext'); xfrm.insertBefore(ext, off.nextSibling) }
        const emu = (v) => Math.max(0, Math.round(v * EMU))
        const nx = emu(next.x)
        const ny = emu(next.y)
        const nw = Math.max(EMU / 2, emu(next.w))
        const nh = Math.max(EMU / 2, emu(next.h))
        if (off.getAttribute('x') === String(nx) && off.getAttribute('y') === String(ny)
            && ext.getAttribute('cx') === String(nw) && ext.getAttribute('cy') === String(nh)) return false
        // Ohne Kinder-Koordinaten einer Gruppe würden diese verrutschen: chOff/chExt festhalten
        if (el.localName === 'grpSp' && !kid(xfrm, A, 'chOff')) {
            xfrm.appendChild(mk(doc, 'a:chOff', { x: off.getAttribute('x') || '0', y: off.getAttribute('y') || '0' }))
            xfrm.appendChild(mk(doc, 'a:chExt', { cx: ext.getAttribute('cx') || '0', cy: ext.getAttribute('cy') || '0' }))
        }
        off.setAttribute('x', String(nx))
        off.setAttribute('y', String(ny))
        ext.setAttribute('cx', String(nw))
        ext.setAttribute('cy', String(nh))
        this.touch(this._slidePart(slide))
        return true
    }

    _addTextbox(slide, rect, text) {
        const part = this._slidePart(slide)
        const doc = this.xml(part)
        const idx = this._idx[slide]
        const tree = idx.tree
        let maxId = 0
        for (const c of descendants(doc.documentElement, P, 'cNvPr')) maxId = Math.max(maxId, num(c.getAttribute('id'), 0))
        const r = {
            x: this.width * 0.1, y: this.height * 0.4, w: this.width * 0.8, h: Math.max(36, this.height * 0.1), ...rect,
        }
        const emu = (v) => String(Math.max(0, Math.round(v * EMU)))
        const para = mk(doc, 'a:p')
        if (text) para.appendChild(mk(doc, 'a:r', {}, mk(doc, 'a:rPr', { lang: 'de-DE', dirty: '0' }), (() => { const t = mk(doc, 'a:t'); setText(t, text); return t })()))
        para.appendChild(mk(doc, 'a:endParaRPr', { lang: 'de-DE', dirty: '0' }))
        const sp = mk(doc, 'p:sp', {},
            mk(doc, 'p:nvSpPr', {},
                mk(doc, 'p:cNvPr', { id: maxId + 1, name: 'TextBox ' + maxId }),
                mk(doc, 'p:cNvSpPr', { txBox: '1' }),
                mk(doc, 'p:nvPr')),
            mk(doc, 'p:spPr', {},
                mk(doc, 'a:xfrm', {}, mk(doc, 'a:off', { x: emu(r.x), y: emu(r.y) }), mk(doc, 'a:ext', { cx: emu(r.w), cy: emu(r.h) })),
                mk(doc, 'a:prstGeom', { prst: 'rect' }, mk(doc, 'a:avLst')),
                mk(doc, 'a:noFill')),
            mk(doc, 'p:txBody', {},
                mk(doc, 'a:bodyPr', { wrap: 'square', rtlCol: '0' }),
                mk(doc, 'a:lstStyle'),
                para))
        // Vor einem eventuellen Erweiterungsblock der Baumes (p:extLst) einfügen
        const ext = kid(tree, P, 'extLst')
        tree.insertBefore(sp, ext)
        this.touch(part)
        return idx.els.length
    }

    _deleteShape(slide, shape) {
        const el = this._shapeEl(slide, shape)
        const part = this._slidePart(slide)
        const rids = new Set()
        const collect = (node) => {
            for (const a of Array.from(node.attributes || [])) if (a.namespaceURI === R) rids.add(a.value)
            for (const c of kids(node)) collect(c)
        }
        collect(el)
        el.parentNode.removeChild(el)
        this.touch(part)
        // Bildverweise, die nur diese Form brauchte, mit aufräumen
        if (!rids.size) return true
        const rest = new Set()
        const walk = (node) => {
            for (const a of Array.from(node.attributes || [])) if (a.namespaceURI === R) rest.add(a.value)
            for (const c of kids(node)) walk(c)
        }
        walk(this.xml(part).documentElement)
        const relsPart = relsName(part)
        const relsDoc = this.xml(relsPart)
        const dropped = []
        for (const rel of kids(relsDoc.documentElement, NS.rel, 'Relationship')) {
            const id = rel.getAttribute('Id')
            if (rids.has(id) && !rest.has(id) && rel.getAttribute('Type').endsWith('/image')) {
                dropped.push(resolvePath(part, rel.getAttribute('Target')))
                rel.parentNode.removeChild(rel)
            }
        }
        if (dropped.length) {
            this.touch(relsPart)
            this._flush()
            this._gc(dropped)
        }
        return true
    }

    // ── Operationen: Folien ──────────────────────────────────────────────

    _allTargets() {
        const set = new Set()
        for (const name of this.pkg.names()) {
            if (!name.endsWith('.rels')) continue
            for (const rel of this._rels(name).values()) if (!rel.external) set.add(rel.target)
        }
        return set
    }

    /** Teile entfernen, auf die nichts mehr zeigt (nur Teile, die Folien gehören) */
    _gc(candidates) {
        const queue = [...candidates]
        const seen = new Set()
        while (queue.length) {
            const part = queue.shift()
            if (seen.has(part) || !this.pkg.has(part) || !OWNED.some((prefix) => part.startsWith(prefix))) continue
            seen.add(part)
            if (this._allTargets().has(part)) continue
            for (const rel of this._partRels(part).values()) if (!rel.external) queue.push(rel.target)
            this._removePart(part)
        }
    }

    _removePart(part) {
        this.pkg.remove(part)
        this.pkg.remove(relsName(part))
        const types = this.xml('[Content_Types].xml')
        for (const o of kids(types.documentElement, CT, 'Override')) {
            if ([ '/' + part, '/' + relsName(part) ].includes(o.getAttribute('PartName'))) o.parentNode.removeChild(o)
        }
        this.touch('[Content_Types].xml')
    }

    _contentTypeOf(part) {
        const types = this.xml('[Content_Types].xml')
        for (const o of kids(types.documentElement, CT, 'Override')) {
            if (o.getAttribute('PartName') === '/' + part) return o.getAttribute('ContentType')
        }
        return null
    }

    _addOverride(part, contentType) {
        if (!contentType) return
        const types = this.xml('[Content_Types].xml')
        const o = types.createElementNS(CT, 'Override')
        o.setAttribute('PartName', '/' + part)
        o.setAttribute('ContentType', contentType)
        types.documentElement.appendChild(o)
        this.touch('[Content_Types].xml')
    }

    _freeName(name) {
        const m = /^(.*?)(\d*)(\.[^./]+)$/.exec(name)
        if (!m) return name + '1'
        const [, stem, , ext] = m
        let max = 0
        for (const n of this.pkg.names()) {
            if (n.startsWith(stem) && n.endsWith(ext)) {
                const d = /^(\d+)$/.exec(n.slice(stem.length, n.length - ext.length))
                if (d) max = Math.max(max, Number(d[1]))
            }
        }
        return stem + (max + 1) + ext
    }

    _nextRid(relsDoc) {
        let max = 0
        for (const rel of kids(relsDoc.documentElement, NS.rel, 'Relationship')) {
            const m = /^rId(\d+)$/.exec(rel.getAttribute('Id'))
            if (m) max = Math.max(max, Number(m[1]))
        }
        return 'rId' + (max + 1)
    }

    _sectionLists() {
        const root = this.xml(this.presPart).documentElement
        return descendants(root, 'http://schemas.microsoft.com/office/powerpoint/2010/main', 'sldIdLst')
            .filter((l) => l.parentNode.localName === 'section')
    }

    _sldIdEls() {
        return kids(kid(this.xml(this.presPart).documentElement, P, 'sldIdLst'), P, 'sldId')
    }

    _addPresRel(target, type) {
        const relsPart = relsName(this.presPart)
        const relsDoc = this.xml(relsPart)
        const id = this._nextRid(relsDoc)
        const rel = relsDoc.createElementNS(NS.rel, 'Relationship')
        rel.setAttribute('Id', id)
        rel.setAttribute('Type', type)
        rel.setAttribute('Target', relPath(this.presPart, target))
        relsDoc.documentElement.appendChild(rel)
        this.touch(relsPart)
        return id
    }

    /** Neue Folie in presentation.xml eintragen (hinter `afterEl`); Abschnitte folgen dem Vorgänger */
    _registerSlide(part, afterEl) {
        const pres = this.xml(this.presPart)
        const list = kid(pres.documentElement, P, 'sldIdLst')
        const rid = this._addPresRel(part, REL_TYPE + 'slide')
        let max = 255
        for (const s of this._sldIdEls()) max = Math.max(max, num(s.getAttribute('id'), 0))
        const sldId = mk(pres, 'p:sldId', { id: max + 1, 'r:id': rid })
        list.insertBefore(sldId, afterEl ? afterEl.nextSibling : list.firstChild)
        const afterId = afterEl?.getAttribute('id')
        for (const section of this._sectionLists()) {
            const entries = kids(section)
            const ref = entries.find((e) => e.getAttribute('id') === afterId)
            if (ref) {
                const entry = ref.cloneNode(false)
                entry.setAttribute('id', String(max + 1))
                section.insertBefore(entry, ref.nextSibling)
            }
        }
        this.touch(this.presPart)
        return max + 1
    }

    _copyOwned(src, map) {
        if (map.has(src)) return map.get(src)
        const dst = this._freeName(src)
        map.set(src, dst)
        this.pkg.write(dst, this.pkg.read(src))
        this._addOverride(dst, this._contentTypeOf(src))
        const rels = relsName(src)
        if (this.pkg.has(rels)) {
            let text = this.pkg.readText(rels)
            for (const rel of this._partRels(src).values()) {
                if (rel.external || !COPY_OWNED.some((p) => rel.target.startsWith(p)) || !this.pkg.has(rel.target)) continue
                const copy = this._copyOwned(rel.target, map)
                text = text.split(`Target="${rel.raw}"`).join(`Target="${relPath(dst, copy)}"`)
            }
            this.pkg.write(relsName(dst), text)
        }
        return dst
    }

    _duplicateSlide(index) {
        const src = this._slidePart(index)
        const dst = this._freeName(src)
        const map = new Map()
        this.pkg.write(dst, this.pkg.read(src))
        this._addOverride(dst, this._contentTypeOf(src))
        const rels = this.pkg.readText(relsName(src))
        if (rels != null) {
            let text = rels
            for (const rel of this._partRels(src).values()) {
                const drop = !rel.external && (/\/notesSlide$/.test(rel.type) || /\/comments$/i.test(rel.type))
                if (drop) {
                    const re = new RegExp('<Relationship\\b[^>]*\\bId="' + rel.id + '"[^>]*/>', 'g')
                    text = text.replace(re, '')
                } else if (!rel.external && COPY_OWNED.some((p) => rel.target.startsWith(p)) && this.pkg.has(rel.target)) {
                    const copy = this._copyOwned(rel.target, map)
                    text = text.split(`Target="${rel.raw}"`).join(`Target="${relPath(dst, copy)}"`)
                }
            }
            this.pkg.write(relsName(dst), text)
        }
        this._registerSlide(dst, this._sldIdEls()[index])
        return true
    }

    _deleteSlide(index) {
        const part = this._slidePart(index)
        const sldIds = this._sldIdEls()
        const target = sldIds[index]
        const rid = target.getAttributeNS(R, 'id')
        const id = target.getAttribute('id')
        const candidates = [...this._partRels(part).values()].filter((r) => !r.external).map((r) => r.target)
        // Eintrag in der Folienliste, in Abschnitten und benutzerdefinierten Vorführungen
        target.parentNode.removeChild(target)
        const pres = this.xml(this.presPart)
        for (const section of this._sectionLists()) {
            for (const e of kids(section)) if (e.getAttribute('id') === id) section.removeChild(e)
        }
        for (const s of descendants(pres.documentElement, P, 'sldId')) {
            if (s.getAttributeNS(R, 'id') === rid) s.parentNode.removeChild(s)
        }
        this.touch(this.presPart)
        const relsPart = relsName(this.presPart)
        const relsDoc = this.xml(relsPart)
        for (const rel of kids(relsDoc.documentElement, NS.rel, 'Relationship')) {
            if (rel.getAttribute('Id') === rid) rel.parentNode.removeChild(rel)
        }
        this.touch(relsPart)
        this._removePart(part)
        this._flush()
        this._gc(candidates)
        return true
    }

    _moveSlide(from, to) {
        const ids = this._sldIdEls()
        const moving = ids[from]
        const list = moving.parentNode
        list.removeChild(moving)
        const rest = ids.filter((_, i) => i !== from)
        list.insertBefore(moving, to >= rest.length ? null : rest[to])
        // Abschnitte: die verschobene Folie gehört in den Abschnitt ihres neuen Vorgängers
        const sections = this._sectionLists()
        if (sections.length) {
            const id = moving.getAttribute('id')
            let entry = null
            for (const section of sections) {
                for (const e of kids(section)) if (e.getAttribute('id') === id) { entry = e; section.removeChild(e) }
            }
            const order = this._sldIdEls()
            const pos = order.indexOf(moving)
            const prevId = pos > 0 ? order[pos - 1].getAttribute('id') : null
            let placed = false
            if (prevId && entry) {
                for (const section of sections) {
                    const ref = kids(section).find((e) => e.getAttribute('id') === prevId)
                    if (ref) { section.insertBefore(entry, ref.nextSibling); placed = true; break }
                }
            }
            if (!placed && entry) sections[0].insertBefore(entry, sections[0].firstChild)
        }
        this.touch(this.presPart)
        return true
    }

    _addSlide(after, layoutKey) {
        const ids = this._sldIdEls()
        const afterEl = ids[Math.max(-1, Math.min(after, ids.length - 1))] || null
        const refPart = this.slides[Math.max(0, Math.min(after, this.slides.length - 1))]?.part
        let layoutPart = layoutKey
        if (!layoutPart && refPart) {
            layoutPart = [...this._partRels(refPart).values()].find((r) => r.type.endsWith('/slideLayout'))?.target
        }
        const layouts = this.listLayouts()
        if (!layoutPart || !layouts.some((l) => l.key === layoutPart)) layoutPart = layouts[0]?.key
        if (!layoutPart) throw new OfficeError('no_layout', 'Kein Folienlayout vorhanden')
        const layout = this._layoutInfo(layoutPart)
        const part = this._freeName('ppt/slides/slide1.xml')
        const ns = `xmlns:a="${A}" xmlns:r="${R}" xmlns:p="${P}"`
        const sps = []
        let id = 2
        for (const sp of kids(layout.tree, P, 'sp')) {
            const ph = kid(kid(kid(sp, P, 'nvSpPr'), P, 'nvPr'), P, 'ph')
            if (!ph || ['dt', 'ftr', 'sldNum', 'pic', 'chart', 'tbl', 'media', 'clipArt', 'dgm'].includes(ph.getAttribute('type'))) continue
            const attrs = ['type', 'idx', 'sz', 'orient'].filter((k) => ph.hasAttribute(k)).map((k) => `${k}="${ph.getAttribute(k)}"`).join(' ')
            sps.push(`<p:sp><p:nvSpPr><p:cNvPr id="${id}" name="Platzhalter ${id}"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph ${attrs}/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang="de-DE"/></a:p></p:txBody></p:sp>`)
            id++
        }
        const xml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<p:sld ${ns}><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>${sps.join('')}</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>`
        this.pkg.write(part, xml)
        this.pkg.write(relsName(part), `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="${NS.rel}"><Relationship Id="rId1" Type="${REL_TYPE}slideLayout" Target="${relPath(part, layoutPart)}"/></Relationships>`)
        this._addOverride(part, refPart ? this._contentTypeOf(refPart) : 'application/vnd.openxmlformats-officedocument.presentationml.slide+xml')
        this._registerSlide(part, afterEl)
        return true
    }
}
