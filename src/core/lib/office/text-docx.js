// src/core/lib/office/text-docx.js
//
// Word-Dokumente (DOCX) für den eingebauten Texteditor lesen und speichern.
//
// Gelesen wird der Dokumentrumpf (word/document.xml) als Folge von Absätzen,
// Tabellen und geschützten Abschnitten. Gespeichert wird durch Flicken: nur die
// Absätze, die im Editor geändert wurden, werden neu geschrieben; alles andere
// im Rumpf und alle übrigen Teile des Pakets (Formatvorlagen, Kopf- und
// Fußzeilen, Fußnoten, Bilder, Kommentare …) bleiben unangetastet.
// Der Abgleich selbst steht in text-common.js.

import { openPackage, OfficeError } from './package.js'
import { NS, kids, kid, is, descendants, attr, nodeXml, insertAfter } from './xml.js'
import {
    createState, addBlock, addCell, addBox, syncBoxes, newContainer, syncBlocks, syncRows, paragraphSignature,
    pushText, buildMarks, readMarks, intAttr, imageMime, warningList,
} from './text-common.js'

const W = NS.w

/** Reihenfolge der Kinder von w:rPr und w:pPr — Word besteht darauf */
const RPR_ORDER = ['rStyle', 'rFonts', 'b', 'bCs', 'i', 'iCs', 'caps', 'smallCaps', 'strike', 'dstrike', 'outline', 'shadow', 'emboss', 'imprint', 'noProof', 'snapToGrid', 'vanish', 'webHidden', 'color', 'spacing', 'w', 'kern', 'position', 'sz', 'szCs', 'highlight', 'u', 'effect', 'bdr', 'shd', 'fitText', 'vertAlign', 'rtl', 'cs', 'em', 'lang', 'eastAsianLayout', 'specVanish', 'oMath']
const PPR_ORDER = ['pStyle', 'keepNext', 'keepLines', 'pageBreakBefore', 'framePr', 'widowControl', 'numPr', 'suppressLineNumbers', 'pBdr', 'shd', 'tabs', 'suppressAutoHyphens', 'kinsoku', 'wordWrap', 'overflowPunct', 'topLinePunct', 'autoSpaceDE', 'autoSpaceDN', 'bidi', 'adjustRightInd', 'snapToGrid', 'spacing', 'ind', 'contextualSpacing', 'mirrorIndents', 'suppressOverlap', 'jc', 'textDirection', 'textAlignment', 'textboxTightWrap', 'outlineLvl', 'divId', 'cnfStyle', 'rPr', 'sectPr', 'pPrChange']

/** Markierungen ohne eigenen Inhalt, die an ihrer Stelle erhalten bleiben */
const ANCHORS = new Set(['bookmarkStart', 'bookmarkEnd', 'commentRangeStart', 'commentRangeEnd', 'permStart', 'permEnd',
    'moveFromRangeStart', 'moveFromRangeEnd', 'moveToRangeStart', 'moveToRangeEnd',
    'customXmlInsRangeStart', 'customXmlInsRangeEnd', 'customXmlDelRangeStart', 'customXmlDelRangeEnd'])
/** Änderungsverfolgung: solche Absätze bleiben geschützt */
const TRACKED = new Set(['ins', 'del', 'moveFrom', 'moveTo'])

const HIGHLIGHT = {
    yellow: '#ffff00', green: '#00ff00', cyan: '#00ffff', magenta: '#ff00ff', blue: '#0000ff', red: '#ff0000',
    darkBlue: '#000080', darkCyan: '#008080', darkGreen: '#008000', darkMagenta: '#800080', darkRed: '#800000',
    darkYellow: '#808000', darkGray: '#808080', lightGray: '#c0c0c0', black: '#000000',
}
const NUM_FORMATS = { decimal: '1', lowerLetter: 'a', upperLetter: 'A', lowerRoman: 'i', upperRoman: 'I' }

const wAttr = (el, name) => attr(el, W, name)
const wKid = (el, name) => kid(el, W, name)
const isW = (node, name) => is(node, W, name)

/** Schalter-Element (w:b, w:i …): vorhanden und nicht ausdrücklich aus */
function onOff(el) {
    const value = wAttr(el, 'val')
    return !(value === '0' || value === 'false' || value === 'off')
}

/** Pfad eines Verweisziels relativ zum verweisenden Teil auflösen */
function resolveTarget(basePart, target) {
    if (target.startsWith('/')) return target.slice(1)
    const parts = basePart.split('/').slice(0, -1)
    for (const piece of target.split('/')) {
        if (piece === '..') parts.pop()
        else if (piece !== '.' && piece !== '') parts.push(piece)
    }
    return parts.join('/')
}

/** Verweise eines Teils: Id → { target (Pfad im Paket oder Adresse), type, external } */
function readRelationships(pkg, part) {
    const slash = part.lastIndexOf('/')
    const relsName = part.slice(0, slash + 1) + '_rels/' + part.slice(slash + 1) + '.rels'
    const map = new Map()
    const doc = pkg.readXml(relsName)
    if (!doc) return map
    for (const rel of kids(doc.documentElement, NS.rel, 'Relationship')) {
        const external = rel.getAttribute('TargetMode') === 'External'
        const target = rel.getAttribute('Target') || ''
        map.set(rel.getAttribute('Id'), {
            target: external ? target : resolveTarget(part, target),
            type: (rel.getAttribute('Type') || '').split('/').pop(),
            external,
        })
    }
    return map
}

/** Hauptteil des Dokuments laut Paketverweisen (üblich: word/document.xml) */
function mainPart(pkg) {
    const rels = pkg.readXml('_rels/.rels')
    if (rels) {
        for (const rel of kids(rels.documentElement, NS.rel, 'Relationship')) {
            if ((rel.getAttribute('Type') || '').endsWith('/officeDocument')) {
                return resolveTarget('', rel.getAttribute('Target') || '')
            }
        }
    }
    return 'word/document.xml'
}

// ───────────────────────────── Formatvorlagen ────────────────────────────────

/** Formatvorlagen lesen: was davon zum Anzeigen und zum Umschalten von Fett/Kursiv gebraucht wird */
function readStyles(pkg, rels) {
    const styles = { byId: new Map(), defaultParagraph: null, rPrDefault: null, pPrDefault: null, headings: {} }
    const part = [...rels.values()].find((rel) => rel.type === 'styles')?.target
    const doc = part ? pkg.readXml(part) : null
    if (!doc) return styles
    const root = doc.documentElement
    const defaults = wKid(root, 'docDefaults')
    styles.rPrDefault = wKid(wKid(defaults, 'rPrDefault'), 'rPr')
    styles.pPrDefault = wKid(wKid(defaults, 'pPrDefault'), 'pPr')
    for (const style of kids(root, W, 'style')) {
        const id = wAttr(style, 'styleId')
        const entry = {
            id,
            type: wAttr(style, 'type'),
            name: wAttr(wKid(style, 'name'), 'val') || '',
            basedOn: wAttr(wKid(style, 'basedOn'), 'val'),
            pPr: wKid(style, 'pPr'),
            rPr: wKid(style, 'rPr'),
        }
        styles.byId.set(id, entry)
        if (entry.type === 'paragraph') {
            if (wAttr(style, 'default') === '1') styles.defaultParagraph = id
            const heading = /^heading ([1-6])$/i.exec(entry.name)
            if (heading && !styles.headings[heading[1]]) styles.headings[heading[1]] = id
        }
    }
    return styles
}

/** Vorlage samt ihren Basisvorlagen, von der Wurzel zum Blatt */
function styleChain(styles, id) {
    const chain = []
    for (let style = styles.byId.get(id), guard = 0; style && guard < 20; style = styles.byId.get(style.basedOn), guard++) {
        chain.unshift(style)
    }
    return chain
}

/** Zeicheneigenschaften aus einem w:rPr in props eintragen (spätere überschreiben frühere) */
function applyRunProps(rPr, props) {
    if (!rPr) return
    for (const el of kids(rPr)) {
        if (el.namespaceURI !== W) continue
        switch (el.localName) {
            case 'b': props.bold = onOff(el); break
            case 'i': props.italic = onOff(el); break
            case 'strike': props.strike = onOff(el); break
            case 'u': props.underline = (wAttr(el, 'val') || 'single') !== 'none'; break
            case 'sz': props.size = Number(wAttr(el, 'val')) / 2 || props.size; break
            case 'color': {
                const value = wAttr(el, 'val')
                props.color = /^[0-9A-Fa-f]{6}$/.test(value || '') ? '#' + value : null
                break
            }
            case 'rFonts': props.font = wAttr(el, 'ascii') || wAttr(el, 'hAnsi') || props.font; break
            case 'highlight': props.highlight = HIGHLIGHT[wAttr(el, 'val')] || null; break
            case 'vertAlign': props.vertAlign = wAttr(el, 'val'); break
        }
    }
}

/** Absatzeigenschaften aus einem w:pPr in props eintragen */
function applyParagraphProps(pPr, props) {
    if (!pPr) return
    for (const el of kids(pPr)) {
        if (el.namespaceURI !== W) continue
        switch (el.localName) {
            case 'jc': props.jc = wAttr(el, 'val'); break
            case 'spacing':
                if (wAttr(el, 'before') != null) props.before = Number(wAttr(el, 'before'))
                if (wAttr(el, 'after') != null) props.after = Number(wAttr(el, 'after'))
                if (wAttr(el, 'line') != null && (wAttr(el, 'lineRule') || 'auto') === 'auto') props.line = Number(wAttr(el, 'line'))
                break
            case 'ind':
                for (const [name, key] of [['left', 'left'], ['start', 'left'], ['firstLine', 'firstLine'], ['hanging', 'hanging']]) {
                    if (wAttr(el, name) != null) props[key] = Number(wAttr(el, name))
                }
                break
            case 'numPr':
                props.numId = wAttr(wKid(el, 'numId'), 'val')
                props.ilvl = Number(wAttr(wKid(el, 'ilvl'), 'val')) || 0
                break
            case 'outlineLvl': props.outline = Number(wAttr(el, 'val')); break
        }
    }
}

// ─────────────────────────────── Aufzählungen ────────────────────────────────

function readNumbering(pkg, rels) {
    const numbering = { abstract: new Map(), nums: new Map() }
    const part = [...rels.values()].find((rel) => rel.type === 'numbering')?.target
    const doc = part ? pkg.readXml(part) : null
    if (!doc) return numbering
    for (const abstractNum of kids(doc.documentElement, W, 'abstractNum')) {
        const levels = new Map()
        for (const lvl of kids(abstractNum, W, 'lvl')) {
            levels.set(Number(wAttr(lvl, 'ilvl')) || 0, {
                format: wAttr(wKid(lvl, 'numFmt'), 'val') || 'decimal',
                text: wAttr(wKid(lvl, 'lvlText'), 'val') || '',
                start: Number(wAttr(wKid(lvl, 'start'), 'val')) || 1,
                pPr: wKid(lvl, 'pPr'),
            })
        }
        numbering.abstract.set(wAttr(abstractNum, 'abstractNumId'), levels)
    }
    for (const num of kids(doc.documentElement, W, 'num')) {
        numbering.nums.set(wAttr(num, 'numId'), wAttr(wKid(num, 'abstractNumId'), 'val'))
    }
    return numbering
}

/** Listenangaben eines Absatzes für die Anzeige (Zeichen/Nummer rechnet der Editor) */
function listInfo(ctx, props) {
    if (!props.numId || props.numId === '0') return null
    const levels = ctx.numbering.abstract.get(ctx.numbering.nums.get(props.numId))
    const level = levels?.get(props.ilvl)
    if (!level) return null
    if (level.format === 'none') return { id: props.numId, depth: props.ilvl, kind: 'none' }
    if (level.format === 'bullet') {
        // Aufzählungszeichen aus Symbolschriften haben keinen sinnvollen Unicode-Wert
        const char = level.text
        const text = !char || /[\uF000-\uF0FF]/.test(char) ? (char === '\uF0A7' ? '▪' : '•') : (char === 'o' ? '◦' : char)
        return { id: props.numId, depth: props.ilvl, kind: 'bullet', text }
    }
    const fmts = []
    for (let i = 0; i <= props.ilvl; i++) fmts.push(NUM_FORMATS[levels.get(i)?.format] || '1')
    return { id: props.numId, depth: props.ilvl, kind: 'number', fmt: fmts[props.ilvl], fmts, text: level.text, start: level.start }
}

// ─────────────────────────────────── Lesen ───────────────────────────────────

/** Eigenschaften eines Absatzes: Vorlage, Ausrichtung, Ebene, Liste, Anzeige */
function paragraphProps(ctx, pPr) {
    const styleId = wAttr(wKid(pPr, 'pStyle'), 'val') || ctx.styles.defaultParagraph
    const chain = styleChain(ctx.styles, styleId)
    const props = {}
    applyParagraphProps(ctx.styles.pPrDefault, props)
    for (const style of chain) applyParagraphProps(style.pPr, props)
    const fromStyle = { numId: props.numId, ilvl: props.ilvl }
    applyParagraphProps(pPr, props)
    // Einzug der Listenebene gilt, solange der Absatz selbst keinen setzt
    const levels = ctx.numbering.abstract.get(ctx.numbering.nums.get(props.numId))
    const levelPPr = levels?.get(props.ilvl || 0)?.pPr
    if (levelPPr) {
        const own = {}
        applyParagraphProps(pPr, own)
        const level = {}
        applyParagraphProps(levelPPr, level)
        for (const key of ['left', 'firstLine', 'hanging']) {
            if (own[key] == null && level[key] != null) props[key] = level[key]
        }
    }
    void fromStyle

    let level = 0
    for (const style of chain) {
        const heading = /^heading ([1-9])$/i.exec(style.name)
        if (heading) level = Math.min(6, Number(heading[1]))
    }
    if (!level && props.outline != null && props.outline < 9) level = Math.min(6, props.outline + 1)

    const align = { center: 'center', right: 'right', end: 'right', both: 'justify', distribute: 'justify' }[props.jc] || 'left'
    const pt = (twips) => Math.round(twips / 2) / 10 + 'pt'
    const css = []
    if (props.before) css.push('margin-top:' + pt(props.before))
    if (props.after != null) css.push('margin-bottom:' + pt(props.after))
    if (props.left) css.push('margin-left:' + pt(props.left))
    if (props.hanging) css.push('text-indent:-' + pt(props.hanging))
    else if (props.firstLine) css.push('text-indent:' + pt(props.firstLine))
    if (props.line) css.push('line-height:' + Math.round(props.line / 240 * 100) / 100)

    return { styleId, chain, align, level, list: listInfo(ctx, props), css: css.join(';') || null }
}

/** Kennung für das Zeichenformat eines Laufs; gleiche Formate teilen sich eine */
function runId(ctx, rPr, para) {
    const key = para.styleId + '\u0000' + (rPr ? nodeXml(rPr) : '')
    let rid = ctx.runKeys.get(key)
    if (rid !== undefined) return rid

    const props = {}
    applyRunProps(ctx.styles.rPrDefault, props)
    for (const style of para.chain) applyRunProps(style.rPr, props)
    for (const style of styleChain(ctx.styles, wAttr(wKid(rPr, 'rStyle'), 'val'))) applyRunProps(style.rPr, props)
    applyRunProps(rPr, props)

    const css = []
    if (props.size) css.push('font-size:' + props.size + 'pt')
    if (props.font) css.push("font-family:'" + props.font.replace(/['\\;]/g, '') + "'")
    if (props.color) css.push('color:' + props.color)
    if (props.highlight) css.push('background-color:' + props.highlight)
    if (props.vertAlign === 'superscript') css.push('vertical-align:super;font-size:smaller')
    if (props.vertAlign === 'subscript') css.push('vertical-align:sub;font-size:smaller')

    rid = ctx.st.runs.length
    ctx.st.runs.push({
        rPr,
        eff: { bold: !!props.bold, italic: !!props.italic, underline: !!props.underline, strike: !!props.strike },
        css: css.join(';') || null,
    })
    ctx.runKeys.set(key, rid)
    return rid
}

/** Unverändert zu erhaltendes Stück im Zustand ablegen; liefert den Editor-Knoten */
function makeAtom(ctx, nodes, kind, label, extra = {}) {
    const aid = ctx.st.atoms.length
    ctx.st.atoms.push({ nodes, kind })
    if (kind === 'note') ctx.counts.notes++
    else if (kind === 'comment') ctx.counts.comments++
    else if (kind === 'object' || kind === 'math' || kind === 'control') ctx.counts.objects++
    return { type: 'atom', attrs: { aid, kind, label: label || '', w: extra.w || null, h: extra.h || null } }
}

/** Bild in einem Stück suchen: { bytes, mime, w, h } oder null */
function findImage(ctx, el) {
    let id = null
    const blip = descendants(el, NS.a, 'blip')[0]
    if (blip) id = attr(blip, NS.r, 'embed')
    if (!id) {
        const imagedata = descendants(el, NS.v, 'imagedata')[0]
        if (imagedata) id = attr(imagedata, NS.r, 'id')
    }
    const rel = id ? ctx.rels.get(id) : null
    if (!rel || rel.external) return null
    const mime = imageMime(rel.target)
    const bytes = ctx.pkg.read(rel.target)
    if (!mime || !bytes) return null
    const extent = descendants(el, NS.wp, 'extent')[0]
    const px = (emu) => Math.round(Number(emu) / 9525) || null
    return { bytes, mime, w: extent ? px(extent.getAttribute('cx')) : null, h: extent ? px(extent.getAttribute('cy')) : null }
}

/** Atom für ein Stück eines Laufs, das kein Text ist (Bild, Fußnote, Seitenumbruch …) */
function atomFromRunChild(ctx, run, rPr, child) {
    const shell = run.cloneNode(false)
    if (rPr) shell.appendChild(rPr.cloneNode(true))
    shell.appendChild(child.cloneNode(true))

    const name = child.localName
    if (child.namespaceURI === W) {
        if (name === 'footnoteReference' || name === 'endnoteReference') return makeAtom(ctx, [shell], 'note', wAttr(child, 'id') || '')
        if (name === 'commentReference') return makeAtom(ctx, [shell], 'comment', '')
        if (name === 'br') return makeAtom(ctx, [shell], 'pagebreak', '')
        if (name === 'sym') return makeAtom(ctx, [shell], 'symbol', '')
        if (name === 'fldChar' || name === 'instrText') return makeAtom(ctx, [shell], 'field', '')
        if (name === 'footnoteRef' || name === 'endnoteRef' || name === 'annotationRef' || name === 'separator' || name === 'continuationSeparator' || name === 'ptab') {
            return makeAtom(ctx, [shell], 'anchor', '')
        }
    }
    // Textfeld: bleibt als Stück im Absatz stehen, sein Inhalt wird bearbeitbar (siehe takeBoxes)
    const boxes = textBoxes(child)
    if (boxes) {
        const copies = textBoxes(shell.lastChild)
        const aid = ctx.st.atoms.length
        ctx.st.atoms.push({ nodes: [shell], kind: 'textbox' })
        // Abbilder: die Ersatzdarstellung in der Datei und die Kopie, die beim Neuschreiben des Absatzes eingesetzt wird
        boxes.forEach((box, i) => ctx.pendingBoxes.push({ el: box.el, mirrors: [...box.mirrors, copies[i].el, ...copies[i].mirrors] }))
        return { type: 'atom', attrs: { aid, kind: 'textbox', label: '', w: null, h: null } }
    }
    const image = findImage(ctx, child)
    if (image) {
        const atom = makeAtom(ctx, [shell], 'image', '', image)
        ctx.images.set(atom.attrs.aid, { bytes: image.bytes, mime: image.mime })
        return atom
    }
    return makeAtom(ctx, [shell], 'object', '')
}

/**
 * Textfelder in einem Laufstück (Zeichnung): je Textfeld sein Inhalt und dessen
 * Ersatzdarstellung für ältere Programme (mc:Fallback), die denselben Text ein
 * zweites Mal trägt. Liefert null, wenn es kein Textfeld gibt oder sich Inhalt
 * und Ersatzdarstellung nicht eindeutig zuordnen lassen — dann bleibt die
 * Zeichnung ein unverändert erhaltenes Objekt.
 */
function textBoxes(root) {
    const under = (el, test) => {
        for (let up = el.parentNode; up && up !== root.parentNode; up = up.parentNode) if (test(up)) return true
        return false
    }
    // Nur die äußeren Textfelder; ein Textfeld im Textfeld findet sich beim Lesen des äußeren
    const top = descendants(root, W, 'txbxContent').filter((el) => !under(el, (up) => isW(up, 'txbxContent')))
    if (!top.length) return null
    const fallback = top.filter((el) => under(el, (up) => is(up, NS.mc, 'Fallback')))
    const main = top.filter((el) => !fallback.includes(el))
    if (!main.length) return fallback.map((el) => ({ el, mirrors: [] }))
    if (fallback.length && fallback.length !== main.length) return null
    return main.map((el, i) => ({ el, mirrors: fallback[i] ? [fallback[i]] : [] }))
}

/** Textfelder, die im gerade gelesenen Absatz verankert sind, als Blöcke */
function takeBoxes(ctx) {
    const pending = ctx.pendingBoxes
    ctx.pendingBoxes = []
    const fieldDepth = ctx.fieldDepth
    const blocks = pending.map((box) => {
        const container = newContainer(ctx.st)
        const src = addBox(ctx.st, { el: box.el, container, mirrors: box.mirrors })
        ctx.fieldDepth = 0
        const content = readContainer(ctx, box.el, container)
        return { type: 'box', attrs: { src }, content: content.length ? content : [{ type: 'paragraph', attrs: { src: -1, align: 'left', level: 0, list: null, css: null } }] }
    })
    ctx.fieldDepth = fieldDepth
    return blocks
}

/** Feldgrenzen in einem Element zählen: +1 je Anfang, −1 je Ende */
function fieldDelta(el) {
    let delta = 0
    for (const fldChar of descendants(el, W, 'fldChar')) {
        const type = wAttr(fldChar, 'fldCharType')
        if (type === 'begin') delta++
        else if (type === 'end') delta--
    }
    return delta
}

/** Sichtbares Ergebnis eines Feldes (Text zwischen "separate" und "end") und seine Art */
function fieldLabel(nodes) {
    let result = ''
    let instruction = ''
    let depth = 0
    let shown = false
    for (const node of nodes) {
        for (const el of [node, ...descendants(node, W, '*')]) {
            if (el.namespaceURI !== W) continue
            if (el.localName === 'fldChar') {
                const type = wAttr(el, 'fldCharType')
                if (type === 'begin') depth++
                else if (type === 'end') depth--
                else if (type === 'separate' && depth === 1) shown = true
            } else if (el.localName === 'instrText' && depth === 1 && !shown) {
                instruction += el.textContent
            } else if (el.localName === 't' && shown) {
                result += el.textContent
            }
        }
    }
    return result || instruction.trim().split(/\s+/)[0] || ''
}

/**
 * Inhalt eines Absatzes (oder Hyperlinks) lesen.
 *
 * @param {Element} parent w:p oder w:hyperlink
 * @param {Object}  link   { hid, href } oder null
 */
function readInline(ctx, parent, para, inline, link) {
    const children = kids(parent)
    for (let i = 0; i < children.length; i++) {
        const child = children[i]
        if (child.namespaceURI !== W) {
            // Formeln und anderes aus fremden Namensräumen
            inline.push(markLink(makeAtom(ctx, [child.cloneNode(true)], child.namespaceURI === NS.m ? 'math' : 'object', ''), link))
            continue
        }
        const name = child.localName
        if (name === 'pPr' || name === 'proofErr') continue

        if (name === 'r') {
            // Feld (Seitenzahl, Datum, Verweis …): vom Anfang bis zum Ende als ein Stück erhalten
            if (fieldDelta(child) > 0) {
                const nodes = []
                let depth = 0
                let j = i
                for (; j < children.length; j++) {
                    nodes.push(children[j].cloneNode(true))
                    depth += fieldDelta(children[j])
                    if (depth <= 0) break
                }
                inline.push(markLink(makeAtom(ctx, nodes, 'field', fieldLabel(nodes)), link))
                i = j
                continue
            }
            readRun(ctx, child, para, inline, link)
            continue
        }
        if (name === 'hyperlink') {
            const hid = ctx.st.links.length
            ctx.st.links.push(child.cloneNode(false))
            const rel = ctx.rels.get(attr(child, NS.r, 'id'))
            const href = rel ? rel.target : (wAttr(child, 'anchor') ? '#' + wAttr(child, 'anchor') : '')
            readInline(ctx, child, para, inline, { hid, href })
            continue
        }
        if (ANCHORS.has(name)) {
            inline.push(markLink(makeAtom(ctx, [child.cloneNode(true)], 'anchor', ''), link))
            continue
        }
        // Inhaltssteuerelemente, einfache Felder und alles Unbekannte: unverändert erhalten
        const kind = name === 'fldSimple' ? 'field' : (name === 'sdt' ? 'control' : 'object')
        inline.push(markLink(makeAtom(ctx, [child.cloneNode(true)], kind, child.textContent.slice(0, 80)), link))
    }
}

/** Atom innerhalb eines Hyperlinks bekommt dessen Marke, damit es beim Schreiben darin bleibt */
function markLink(atom, link) {
    if (link) atom.marks = [{ type: 'link', attrs: { hid: link.hid, href: link.href } }]
    return atom
}

/** Einen Lauf (w:r) in Textstücke, Umbrüche und Atome zerlegen */
function readRun(ctx, run, para, inline, link) {
    const rPr = wKid(run, 'rPr')
    const rid = runId(ctx, rPr, para)
    const info = ctx.st.runs[rid]
    const marks = buildMarks({ rid, css: info.css, ...info.eff, hid: link?.hid ?? null, href: link?.href || '' })
    for (const child of kids(run)) {
        if (child === rPr) continue
        if (child.namespaceURI === W) {
            const name = child.localName
            if (name === 't') { pushText(inline, child.textContent, marks); continue }
            if (name === 'tab') { pushText(inline, '\t', marks); continue }
            if (name === 'noBreakHyphen') { pushText(inline, '\u2011', marks); continue }
            if (name === 'softHyphen') { pushText(inline, '\u00AD', marks); continue }
            if (name === 'lastRenderedPageBreak') continue
            if (name === 'cr' || (name === 'br' && (wAttr(child, 'type') || 'textWrapping') === 'textWrapping')) {
                inline.push(markLink({ type: 'hardBreak' }, link))
                continue
            }
        }
        inline.push(markLink(atomFromRunChild(ctx, run, rPr, child), link))
    }
}

/** Vorschautext eines geschützten Abschnitts */
function previewText(el) {
    let text = ''
    for (const t of descendants(el, W, 't')) {
        text += t.textContent
        if (text.length > 240) break
    }
    return text.replace(/\s+/g, ' ').trim().slice(0, 240)
}

/** Geschützten Abschnitt eintragen */
function readLocked(ctx, el, containerId, kind) {
    const src = addBlock(ctx.st, containerId, { type: 'locked', el, unit: el })
    if (kind === 'tracked') ctx.counts.tracked_changes++
    else ctx.counts.locked++
    return { type: 'locked', attrs: { src, kind, text: previewText(el) } }
}

/** Absatz lesen */
function readParagraph(ctx, p, containerId) {
    const insideField = ctx.fieldDepth > 0
    ctx.fieldDepth = Math.max(0, ctx.fieldDepth + fieldDelta(p))
    if (kids(p).some((child) => child.namespaceURI === W && TRACKED.has(child.localName))) {
        return readLocked(ctx, p, containerId, 'tracked')
    }
    // Feld, das über mehrere Absätze reicht (Inhaltsverzeichnis): nicht zerlegbar
    if (insideField || ctx.fieldDepth > 0) return readLocked(ctx, p, containerId, 'field')

    const pPr = wKid(p, 'pPr')
    const para = paragraphProps(ctx, pPr)
    const inline = []
    readInline(ctx, p, para, inline, null)

    const firstRun = inline.find((node) => node.type === 'text')
    const node = { type: 'paragraph', attrs: { src: null, align: para.align, level: para.level, list: para.list, css: para.css } }
    if (inline.length) node.content = inline
    node.attrs.src = addBlock(ctx.st, containerId, {
        type: 'paragraph',
        el: p,
        unit: p,
        sig: paragraphSignature(node),
        align: para.align,
        level: para.level,
        defaultRid: firstRun ? readMarks(firstRun).rid : null,
    })
    return node
}

/** Tabelle lesen (oder als geschützten Abschnitt, wenn ihr Aufbau zu eigen ist) */
function readTable(ctx, tbl, containerId) {
    const rows = []
    let plain = true
    let merged = false
    for (const child of kids(tbl)) {
        if (isW(child, 'tr')) rows.push(child)
        else if (!(isW(child, 'tblPr') || isW(child, 'tblGrid') || (child.namespaceURI === W && ANCHORS.has(child.localName)))) plain = false
    }
    const layout = rows.map((tr) => {
        const cells = []
        for (const child of kids(tr)) {
            if (isW(child, 'tc')) {
                const tcPr = wKid(child, 'tcPr')
                if (wKid(tcPr, 'vMerge') || wKid(tcPr, 'hMerge')) merged = true
                cells.push({ el: child, span: Number(wAttr(wKid(tcPr, 'gridSpan'), 'val')) || 1, tcPr })
            } else if (isW(child, 'trPr')) {
                if (wKid(child, 'gridBefore') || wKid(child, 'gridAfter') || wKid(child, 'ins') || wKid(child, 'del')) plain = false
            } else if (!(isW(child, 'tblPrEx') || (child.namespaceURI === W && ANCHORS.has(child.localName)))) {
                plain = false
            }
        }
        return cells
    })
    const width = (cells) => cells.reduce((sum, cell) => sum + cell.span, 0)
    if (!rows.length || layout.some((cells) => !cells.length || width(cells) !== width(layout[0]))) plain = false
    if (!plain) return readLocked(ctx, tbl, containerId, 'table')

    const src = addBlock(ctx.st, containerId, { type: 'table', el: tbl, unit: tbl, rows: [] })
    const block = ctx.st.blocks[src]
    if (merged) ctx.counts.tables_fixed++
    // Schlichte Tabelle (keine verbundenen Zellen): hier lassen sich auch Spalten einfügen und löschen
    block.simple = !merged && layout.every((cells) => cells.every((cell) => cell.span === 1))
    block.cols = width(layout[0])
    const node = { type: 'table', attrs: { src, fixed: merged }, content: [] }
    rows.forEach((tr, index) => {
        const rowId = ctx.st.rows.length
        const row = { el: tr, table: src, cells: [] }
        ctx.st.rows.push(row)
        block.rows.push(rowId)
        const rowNode = { type: 'tableRow', attrs: { src: rowId }, content: [] }
        for (const cell of layout[index]) {
            const container = newContainer(ctx.st)
            const record = { el: cell.el, container, row: rowId, col: row.cells.length }
            row.cells.push(record)
            const fill = wAttr(wKid(cell.tcPr, 'shd'), 'fill')
            const content = readContainer(ctx, cell.el, container)
            rowNode.content.push({
                type: 'tableCell',
                attrs: { src: addCell(ctx.st, record), colspan: cell.span, rowspan: 1, colwidth: null, css: /^[0-9A-Fa-f]{6}$/.test(fill || '') ? 'background-color:#' + fill : null },
                // Eine Zelle ohne Absatz ist ungültig, kommt aber vor: leer anzeigen
                content: content.length ? content : [{ type: 'paragraph', attrs: { src: -1, align: 'left', level: 0, list: null, css: null } }],
            })
        }
        node.content.push(rowNode)
    })
    return node
}

/** Blöcke eines Behälters (Rumpf oder Zelle) lesen */
function readContainer(ctx, containerEl, containerId) {
    const blocks = []
    for (const child of kids(containerEl)) {
        if (child.namespaceURI === W) {
            const name = child.localName
            if (name === 'p') {
                blocks.push(readParagraph(ctx, child, containerId))
                if (ctx.pendingBoxes.length) blocks.push(...takeBoxes(ctx))
                continue
            }
            if (name === 'tbl') { blocks.push(readTable(ctx, child, containerId)); continue }
            if (name === 'sectPr' || name === 'tcPr' || name === 'proofErr' || ANCHORS.has(name)) continue
            blocks.push(readLocked(ctx, child, containerId, name === 'sdt' ? 'control' : 'object'))
            continue
        }
        blocks.push(readLocked(ctx, child, containerId, 'object'))
    }
    return blocks
}

/** Dokument öffnen und vollständig einlesen */
function readDocx(bytes) {
    const pkg = openPackage(bytes)
    const part = mainPart(pkg)
    const doc = pkg.readXml(part)
    const body = doc ? wKid(doc.documentElement, 'body') : null
    if (!body) throw new OfficeError('not_docx', 'Kein Word-Dokument: der Dokumentrumpf fehlt')

    const rels = readRelationships(pkg, part)
    const ctx = {
        pkg, part, doc, body, rels,
        st: createState(),
        styles: readStyles(pkg, rels),
        numbering: readNumbering(pkg, rels),
        runKeys: new Map(),
        images: new Map(),
        counts: { tracked_changes: 0, locked: 0, header_footer: 0, notes: 0, comments: 0, objects: 0, tables_fixed: 0 },
        fieldDepth: 0,
        pendingBoxes: [],
    }
    const content = readContainer(ctx, body, 'body')
    if (!content.length) {
        content.push({ type: 'paragraph', attrs: { src: -1, align: 'left', level: 0, list: null, css: null } })
    }

    // Seitenformat: letzte Abschnittsangabe des Rumpfs (Maße in Zwanzigstel Punkt)
    const sectPr = kids(body, W, 'sectPr').pop() || null
    const pgSz = wKid(sectPr, 'pgSz')
    const pgMar = wKid(sectPr, 'pgMar')
    const twips = (el, name, fallback) => (el && wAttr(el, name) != null ? Number(wAttr(el, name)) : fallback)
    const page = {
        width: twips(pgSz, 'w', 11906), height: twips(pgSz, 'h', 16838),
        top: twips(pgMar, 'top', 1417), bottom: twips(pgMar, 'bottom', 1134),
        left: twips(pgMar, 'left', 1417), right: twips(pgMar, 'right', 1417),
    }
    ctx.textWidth = Math.max(1440, page.width - page.left - page.right)
    if ([...rels.values()].some((rel) => rel.type === 'header' || rel.type === 'footer')) ctx.counts.header_footer = 1
    const lastBlock = kids(body).filter((el) => !isW(el, 'sectPr')).pop()
    ctx.endsWithTable = isW(lastBlock, 'tbl')

    const mm = (value) => Math.round(value / 1440 * 254) / 10
    return {
        ctx,
        content: { type: 'doc', content },
        page: {
            width: mm(page.width), height: mm(page.height),
            marginTop: mm(page.top), marginBottom: mm(page.bottom), marginLeft: mm(page.left), marginRight: mm(page.right),
        },
        headingLevels: Object.keys(ctx.styles.headings).map(Number).sort(),
        warnings: warningList(ctx.counts),
    }
}

// ───────────────────────────────── Schreiben ─────────────────────────────────

function wEl(ctx, name, attrs = {}) {
    const el = ctx.doc.createElementNS(W, 'w:' + name)
    for (const [key, value] of Object.entries(attrs)) el.setAttributeNS(W, 'w:' + key, String(value))
    return el
}

/** Kind an der Stelle einfügen, die das Format für seinen Namen vorsieht */
function insertOrdered(parent, el, order) {
    const index = order.indexOf(el.localName)
    for (const child of kids(parent)) {
        const at = child.namespaceURI === W ? order.indexOf(child.localName) : -1
        if (at === -1 || at > index) {
            parent.insertBefore(el, child)
            return
        }
    }
    parent.appendChild(el)
}

function removeKids(parent, names) {
    for (const child of kids(parent)) {
        if (child.namespaceURI === W && names.includes(child.localName)) parent.removeChild(child)
    }
}

/** Fett, kursiv, unterstrichen, durchgestrichen ausdrücklich ein- oder ausschalten */
function setToggle(ctx, rPr, key, on) {
    const [name, twin] = { bold: ['b', 'bCs'], italic: ['i', 'iCs'], strike: ['strike', null], underline: ['u', null] }[key]
    removeKids(rPr, twin ? [name, twin] : [name])
    if (key === 'underline') {
        insertOrdered(rPr, wEl(ctx, 'u', { val: on ? 'single' : 'none' }), RPR_ORDER)
        return
    }
    insertOrdered(rPr, on ? wEl(ctx, name) : wEl(ctx, name, { val: '0' }), RPR_ORDER)
    if (twin) insertOrdered(rPr, on ? wEl(ctx, twin) : wEl(ctx, twin, { val: '0' }), RPR_ORDER)
}

/** Zeichenformat für ein Textstück: das der Datei (rid), angepasst an die Marken im Editor */
function buildRunProps(ctx, marks, fallbackRid) {
    const rid = marks.rid ?? fallbackRid
    const info = rid != null ? ctx.st.runs[rid] : null
    let rPr = info?.rPr ? info.rPr.cloneNode(true) : null
    const eff = info?.eff || { bold: false, italic: false, underline: false, strike: false }
    for (const key of ['bold', 'italic', 'underline', 'strike']) {
        if (marks[key] !== eff[key]) {
            if (!rPr) rPr = wEl(ctx, 'rPr')
            setToggle(ctx, rPr, key, marks[key])
        }
    }
    return rPr && rPr.firstChild ? rPr : null
}

/** Absatz aus dem Editor als w:p schreiben */
function writeParagraph(ctx, node, tpl, isNew) {
    const p = tpl && !isNew ? tpl.el.cloneNode(false) : wEl(ctx, 'p')
    const tplPPr = tpl ? wKid(tpl.el, 'pPr') : null
    let pPr = tplPPr ? tplPPr.cloneNode(true) : null
    // Abschnitts- und Seitenwechsel gehören zum Absatz der Datei, nicht zu seinen Abkömmlingen
    if (pPr && isNew) removeKids(pPr, ['sectPr', 'pageBreakBefore', 'pPrChange'])

    const align = node.attrs?.align || 'left'
    if (align !== (tpl?.align || 'left')) {
        if (!pPr) pPr = wEl(ctx, 'pPr')
        removeKids(pPr, ['jc'])
        insertOrdered(pPr, wEl(ctx, 'jc', { val: align === 'justify' ? 'both' : align }), PPR_ORDER)
    }
    const level = node.attrs?.level || 0
    if (level !== (tpl?.level || 0)) {
        const styleId = level ? ctx.styles.headings[level] : null
        if (!level || styleId) {
            if (!pPr) pPr = wEl(ctx, 'pPr')
            removeKids(pPr, ['pStyle', 'outlineLvl'])
            if (styleId) insertOrdered(pPr, wEl(ctx, 'pStyle', { val: styleId }), PPR_ORDER)
        }
    }
    if (pPr && pPr.firstChild) p.appendChild(pPr)

    let parent = p
    let openLink = null
    for (const item of node.content || []) {
        const marks = readMarks(item)
        // Hyperlink der Datei: zusammenhängende Stücke kommen wieder in seine Hülle
        if (marks.hid !== openLink) {
            openLink = marks.hid
            parent = p
            if (openLink != null && ctx.st.links[openLink]) {
                parent = ctx.st.links[openLink].cloneNode(false)
                p.appendChild(parent)
            }
        }
        if (item.type === 'text') {
            const rPr = buildRunProps(ctx, marks, tpl?.defaultRid ?? null)
            const pieces = item.text.split('\t')
            const r = wEl(ctx, 'r')
            if (rPr) r.appendChild(rPr)
            pieces.forEach((piece, index) => {
                if (index > 0) r.appendChild(wEl(ctx, 'tab'))
                if (!piece) return
                const t = wEl(ctx, 't')
                t.setAttributeNS(NS.xml, 'xml:space', 'preserve')
                t.appendChild(ctx.doc.createTextNode(piece))
                r.appendChild(t)
            })
            parent.appendChild(r)
        } else if (item.type === 'hardBreak') {
            const r = wEl(ctx, 'r')
            r.appendChild(wEl(ctx, 'br'))
            parent.appendChild(r)
        } else if (item.type === 'atom') {
            const aid = intAttr(item, 'aid')
            const atom = aid != null ? ctx.st.atoms[aid] : null
            if (!atom) continue
            // Lesezeichen, Fußnoten- und Kommentarverweise gibt es je Dokument nur einmal
            if (['anchor', 'note', 'comment'].includes(atom.kind)) {
                if (ctx.st.emittedAnchors.has(aid)) continue
                ctx.st.emittedAnchors.add(aid)
            }
            for (const original of atom.nodes) parent.appendChild(original.cloneNode(true))
        }
    }
    return p
}

/** Stelle für das erste Element eines Behälters: hinter den Zelleneigenschaften, vor allem anderen */
function insertFirst(containerEl, el) {
    const first = kids(containerEl).find((child) => !isW(child, 'tcPr'))
    if (first) containerEl.insertBefore(el, first)
    else containerEl.appendChild(el)
}

/** Zelle muss mit einem Absatz enden */
function closeCell(ctx, tc) {
    const last = kids(tc).pop()
    if (!isW(last, 'p')) tc.appendChild(wEl(ctx, 'p'))
}

function docxAdapter(ctx) {
    const ad = {
        // Geänderter Inhalt eines Textfelds: in seine Abbilder übernehmen (Ersatzdarstellung, Kopie im Absatz)
        boxSynced: (box) => {
            for (const mirror of box.mirrors || []) {
                while (mirror.firstChild) mirror.removeChild(mirror.firstChild)
                for (const child of Array.from(box.el.childNodes)) mirror.appendChild(child.cloneNode(true))
            }
        },
        paragraph: (node, tpl, st, isNew) => writeParagraph(ctx, node, tpl, isNew),
        insert(el, tpl, cursor, containerEl) {
            if (cursor) insertAfter(el, cursor)
            else insertFirst(containerEl, el)
            return el
        },
        move(block, cursor, containerEl) {
            block.el.parentNode.removeChild(block.el)
            return ad.insert(block.el, null, cursor, containerEl)
        },
        remove(block) {
            if (block.el.parentNode) block.el.parentNode.removeChild(block.el)
        },
        syncTable: (block, node, st) => syncRows(block, node, st, ad),
        newRow(rowNode, tplRow, st) {
            const tr = tplRow ? tplRow.el.cloneNode(false) : wEl(ctx, 'tr')
            if (tplRow) {
                for (const child of kids(tplRow.el)) {
                    if (isW(child, 'trPr') || isW(child, 'tblPrEx')) tr.appendChild(child.cloneNode(true))
                }
            }
            const cells = rowNode.content || []
            cells.forEach((cellNode, index) => {
                const tplCell = tplRow ? tplRow.cells[Math.min(index, tplRow.cells.length - 1)] : null
                tr.appendChild(ad.newCell(cellNode, tplCell, st, cells.length).el)
            })
            return tr
        },
        /** Zelle neu schreiben; sie übernimmt Rahmen, Füllung und Schrift der Vorlagezelle */
        newCell(cellNode, tplCell, st, cellsInRow = 1) {
            const tc = tplCell ? tplCell.el.cloneNode(false) : wEl(ctx, 'tc')
            const tplTcPr = tplCell ? wKid(tplCell.el, 'tcPr') : null
            if (tplTcPr) {
                const tcPr = tplTcPr.cloneNode(true)
                removeKids(tcPr, ['vMerge', 'hMerge'])
                tc.appendChild(tcPr)
            } else {
                const tcPr = wEl(ctx, 'tcPr')
                const span = Number(cellNode.attrs?.colspan) || 1
                tcPr.appendChild(wEl(ctx, 'tcW', { w: Math.round(ctx.textWidth / Math.max(1, ctx.newTableCols || cellsInRow) * span), type: 'dxa' }))
                if (span > 1) tcPr.appendChild(wEl(ctx, 'gridSpan', { val: span }))
                tc.appendChild(tcPr)
            }
            const fallback = tplCell
                ? (st.containers.get(tplCell.container) || []).map((src) => st.blocks[src]).find((block) => block.type === 'paragraph')
                : null
            const container = newContainer(st)
            syncBlocks(tc, container, cellNode.content, st, ad, { fallback })
            closeCell(ctx, tc)
            return { el: tc, container }
        },
        insertCell(cellEl, cursor, row) {
            if (cursor) {
                insertAfter(cellEl, cursor)
                return
            }
            const first = kids(row.el, W, 'tc')[0]
            if (first) row.el.insertBefore(cellEl, first)
            else row.el.appendChild(cellEl)
        },
        removeCell(cell) {
            if (cell.el.parentNode) cell.el.parentNode.removeChild(cell.el)
        },
        /**
         * Spaltenraster nach dem Einfügen/Löschen von Spalten: eine neue Spalte ist so
         * breit wie ihre Nachbarin; danach werden alle Spalten so gestaucht oder
         * gestreckt, dass die Tabelle so breit bleibt wie vorher (sie soll nicht über
         * den Seitenrand wachsen).
         */
        syncColumns(block, map) {
            const tbl = block.el
            let grid = wKid(tbl, 'tblGrid')
            let before = grid ? kids(grid, W, 'gridCol').map((col) => Number(wAttr(col, 'w')) || 0) : []
            if (before.length !== block.cols || before.some((w) => !(w > 0))) {
                before = Array.from({ length: block.cols }, () => Math.round(ctx.textWidth / Math.max(1, block.cols)))
            }
            const total = before.reduce((sum, w) => sum + w, 0)
            const raw = map.map((col, index) => {
                if (col != null) return before[col]
                const left = map.slice(0, index).reverse().find((c) => c != null)
                const right = map.slice(index + 1).find((c) => c != null)
                return before[left ?? right ?? 0] || Math.round(total / map.length)
            })
            const rawTotal = raw.reduce((sum, w) => sum + w, 0) || 1
            const widths = raw.map((w) => Math.max(1, Math.round(w * total / rawTotal)))

            if (!grid) {
                grid = wEl(ctx, 'tblGrid')
                const tblPr = wKid(tbl, 'tblPr')
                if (tblPr) insertAfter(grid, tblPr)
                else tbl.insertBefore(grid, tbl.firstChild)
            }
            for (const col of kids(grid, W, 'gridCol')) grid.removeChild(col)
            const rest = grid.firstChild // z.B. tblGridChange: steht hinter den Spalten
            for (const w of widths) grid.insertBefore(wEl(ctx, 'gridCol', { w }), rest)

            for (const tr of kids(tbl, W, 'tr')) {
                const cells = kids(tr, W, 'tc')
                if (cells.length !== widths.length) continue
                cells.forEach((tc, index) => {
                    let tcPr = wKid(tc, 'tcPr')
                    if (!tcPr) {
                        tcPr = wEl(ctx, 'tcPr')
                        tc.insertBefore(tcPr, tc.firstChild)
                    }
                    let tcW = wKid(tcPr, 'tcW')
                    if (!tcW) {
                        tcW = wEl(ctx, 'tcW')
                        // tcW steht in tcPr ganz vorn, nur cnfStyle davor
                        const cnf = wKid(tcPr, 'cnfStyle')
                        if (cnf) insertAfter(tcW, cnf)
                        else tcPr.insertBefore(tcW, tcPr.firstChild)
                    }
                    if (wAttr(tcW, 'type') === 'pct') {
                        tcW.setAttributeNS(W, 'w:w', String(Math.round(5000 * widths[index] / total)))
                    } else {
                        tcW.setAttributeNS(W, 'w:w', String(widths[index]))
                        tcW.setAttributeNS(W, 'w:type', 'dxa')
                    }
                })
            }
        },
        insertRow(rowEl, cursor, block) {
            if (rowEl.parentNode) rowEl.parentNode.removeChild(rowEl)
            if (cursor) {
                insertAfter(rowEl, cursor)
                return
            }
            const first = kids(block.el, W, 'tr')[0]
            if (first) block.el.insertBefore(rowEl, first)
            else block.el.appendChild(rowEl)
        },
        removeRow(row) {
            if (row.el.parentNode) row.el.parentNode.removeChild(row.el)
        },
        newTable(node, tplBlock, st) {
            const rows = node.content || []
            const tbl = tplBlock ? tplBlock.el.cloneNode(false) : wEl(ctx, 'tbl')
            const cols = Math.max(1, ...rows.map((row) => (row.content || []).reduce((sum, cell) => sum + (Number(cell.attrs?.colspan) || 1), 0)))
            if (tplBlock) {
                for (const child of kids(tplBlock.el)) {
                    if (isW(child, 'tblPr') || isW(child, 'tblGrid')) tbl.appendChild(child.cloneNode(true))
                }
            } else {
                // Schlichte Tabelle über die Textbreite mit dünnen Linien
                const tblPr = wEl(ctx, 'tblPr')
                tblPr.appendChild(wEl(ctx, 'tblW', { w: 0, type: 'auto' }))
                const borders = wEl(ctx, 'tblBorders')
                for (const side of ['top', 'left', 'bottom', 'right', 'insideH', 'insideV']) {
                    borders.appendChild(wEl(ctx, side, { val: 'single', sz: 4, space: 0, color: 'auto' }))
                }
                tblPr.appendChild(borders)
                tbl.appendChild(tblPr)
                const grid = wEl(ctx, 'tblGrid')
                for (let i = 0; i < cols; i++) grid.appendChild(wEl(ctx, 'gridCol', { w: Math.round(ctx.textWidth / cols) }))
                tbl.appendChild(grid)
            }
            ctx.newTableCols = cols
            rows.forEach((rowNode, index) => {
                const tplRow = tplBlock ? st.rows[tplBlock.rows[Math.min(index, tplBlock.rows.length - 1)]] : null
                tbl.appendChild(ad.newRow(rowNode, tplRow, st))
            })
            ctx.newTableCols = 0
            return tbl
        },
    }
    return ad
}

// ─────────────────────────────── Schnittstelle ───────────────────────────────

/**
 * Word-Dokument für den Editor öffnen.
 *
 * @param {Uint8Array} bytes Inhalt der Datei
 * @returns {{
 *   format: 'docx',
 *   content: Object,            Dokument für Tiptap (JSON, passend zu text-schema.js)
 *   page: Object,               Seitenformat in Millimetern (width, height, marginTop …)
 *   headingLevels: number[],    Überschriftsebenen, die das Dokument kennt
 *   images: Map,                aid → { bytes, mime } zum Anzeigen
 *   warnings: Object[],         { code, count } für Inhalte, die erhalten, aber nicht bearbeitbar sind
 *   save: Function              (Dokument aus dem Editor als JSON) → Uint8Array
 * }}
 */
export function loadDocx(bytes) {
    const loaded = readDocx(bytes)
    return {
        format: 'docx',
        content: loaded.content,
        page: loaded.page,
        headingLevels: loaded.headingLevels,
        images: loaded.ctx.images,
        warnings: loaded.warnings,
        /**
         * Stand des Editors in die Datei schreiben. Geht immer vom geladenen
         * Original aus, darf also beliebig oft aufgerufen werden.
         */
        save(editorDoc) {
            const { ctx } = readDocx(bytes)
            const ad = docxAdapter(ctx)
            syncBoxes(editorDoc?.content || [], ctx.st, ad)
            syncBlocks(ctx.body, 'body', editorDoc?.content || [], ctx.st, ad)
            if (ctx.st.dirty) {
                // Der Rumpf endet mit einem Absatz — auch wenn die letzte Tabelle neu ist
                const last = kids(ctx.body).filter((el) => !isW(el, 'sectPr')).pop()
                if (isW(last, 'tbl') && !ctx.endsWithTable) insertAfter(wEl(ctx, 'p'), last)
                ctx.pkg.markXmlChanged(ctx.part)
            }
            return ctx.pkg.save()
        },
    }
}
