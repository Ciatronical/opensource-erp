// src/core/lib/office/slides-render.js
//
// Darstellung der Folien als HTML/CSS und Rückweg aus dem bearbeiteten HTML in
// Absatztexte. Reine Funktionen ohne Vue und ohne Browser-Abhängigkeit (die
// DOM-Teile arbeiten nur mit nodeType/childNodes/getAttribute), damit sie
// unter Node mit xmldom getestet werden können.
//
// Maße im Modell sind Punkt; die Oberfläche setzt sie 1:1 als CSS-Pixel und
// skaliert die ganze Folie mit transform: scale().

import { FIELD_CHAR, BREAK_CHAR } from './slides-core.js'

/** HTML-Sonderzeichen ersetzen */
export function esc(text) {
    return String(text).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
}

const px = (v) => `${Math.round(v * 100) / 100}px`

/**
 * Lage und Aussehen einer Form als CSS.
 *
 * @param {object} shape Form aus dem Modell
 * @param {{x,y,w,h}} [rect] abweichende Lage (beim Ziehen)
 * @param {{x:number,y:number}} [origin] Ursprung (Gruppenkinder liegen relativ zur Gruppe)
 */
export function shapeStyle(shape, rect = null, origin = { x: 0, y: 0 }) {
    const r = rect || shape
    const parts = [
        `left:${px(r.x - origin.x)}`, `top:${px(r.y - origin.y)}`, `width:${px(r.w)}`, `height:${px(r.h)}`,
    ]
    const transforms = []
    if (shape.rot) transforms.push(`rotate(${Math.round(shape.rot * 100) / 100}deg)`)
    if (shape.kind !== 'text' && (shape.flipH || shape.flipV)) transforms.push(`scale(${shape.flipH ? -1 : 1},${shape.flipV ? -1 : 1})`)
    if (transforms.length) parts.push(`transform:${transforms.join(' ')}`)
    if (shape.kind === 'text' || shape.kind === 'shape') {
        if (shape.geom !== 'line') {
            if (shape.fill) parts.push(`background:${shape.fill}`)
            if (shape.stroke) {
                parts.push(`border:${px(Math.max(0.5, shape.stroke.width))} ${shape.stroke.dash === 'solid' ? 'solid' : 'dashed'} ${shape.stroke.color}`)
            }
            if (shape.geom === 'ellipse') parts.push('border-radius:50%')
            else if (shape.geom === 'roundRect') parts.push(`border-radius:${px(Math.min(r.w, r.h) * 0.16)}`)
        }
    } else if (shape.kind === 'image' && shape.stroke) {
        parts.push(`border:${px(Math.max(0.5, shape.stroke.width))} solid ${shape.stroke.color}`)
    }
    return parts.join(';')
}

/** Stil des Textbereichs einer Form (Abstand zum Rand, Ausrichtung nach oben/Mitte/unten) */
export function textBoxStyle(shape) {
    const i = shape.insets || { l: 7.2, t: 3.6, r: 7.2, b: 3.6 }
    const justify = shape.anchor === 'ctr' ? 'center' : shape.anchor === 'b' ? 'flex-end' : 'flex-start'
    const parts = [
        `padding:${px(i.t)} ${px(i.r)} ${px(i.b)} ${px(i.l)}`,
        `justify-content:${justify}`,
        shape.wrap === false ? 'white-space:pre' : 'white-space:pre-wrap',
    ]
    if (shape.vertical === 'vert' || shape.vertical === 'eaVert') parts.push('writing-mode:vertical-rl')
    else if (shape.vertical === 'vert270') parts.push('writing-mode:vertical-rl', 'transform:rotate(180deg)')
    return parts.join(';')
}

function runStyle(run, para) {
    const parts = []
    if (run.size && run.size !== para.size) parts.push(`font-size:${px(run.size)}`)
    if (run.color && run.color !== para.color) parts.push(`color:${run.color}`)
    if (run.bold) parts.push('font-weight:700')
    if (run.italic) parts.push('font-style:italic')
    if (run.underline) parts.push('text-decoration:underline')
    if (run.font && run.font !== para.font) parts.push(`font-family:${fontFamily(run.font)}`)
    if (run.baseline > 0) parts.push('vertical-align:super;font-size:0.7em')
    else if (run.baseline < 0) parts.push('vertical-align:sub;font-size:0.7em')
    return parts.join(';')
}

function fontFamily(name) {
    return `'${String(name).replace(/['"\\;<>]/g, '')}',sans-serif`
}

function paraStyle(p) {
    const parts = [
        `font-size:${px(p.size || 18)}`,
        `text-align:${{ l: 'left', r: 'right', ctr: 'center', just: 'justify' }[p.align] || 'left'}`,
        `padding-left:${px(Math.max(0, p.marL))}`,
        `text-indent:${px(p.indent || 0)}`,
        `margin:${px(p.spaceBefore || 0)} 0 ${px(p.spaceAfter || 0)} 0`,
        `line-height:${p.lineHeightPt ? px(p.lineHeightPt) : (p.lineHeight ? Math.round(p.lineHeight * 120) / 100 : 1.2)}`,
    ]
    if (p.color) parts.push(`color:${p.color}`)
    if (p.font) parts.push(`font-family:${fontFamily(p.font)}`)
    if (p.bullet) parts.push(`--hang:${px(Math.max(0, -(p.indent || 0)))}`)
    return parts.join(';')
}

/**
 * Absätze einer Textform als HTML. Jeder Absatz ist ein div mit data-p (Nummer
 * im Modell); Felder sind nicht bearbeitbare Spans, Aufzählungszeichen kommen
 * aus CSS (data-bullet), damit sie nie im Text landen.
 */
export function textHtml(shape) {
    return (shape.paragraphs || []).map((p, i) => {
        const bullet = p.bullet ? ` data-bullet="${esc(p.bullet)}"` : ''
        const bulletColor = p.bullet && p.bulletColor ? `;--bullet-color:${p.bulletColor}` : ''
        let inner = ''
        let endsWithBreak = false
        for (const run of p.runs) {
            endsWithBreak = run.type === 'br'
            if (run.type === 'br') inner += '<br>'
            else if (run.type === 'field') inner += `<span data-field="1" contenteditable="false" style="${esc(runStyle(run, p))}">${esc(run.text)}</span>`
            else if (run.len) inner += `<span style="${esc(runStyle(run, p))}">${esc(run.text)}</span>`
        }
        // Platzhalter, damit leere Zeilen Höhe behalten
        if (!inner || endsWithBreak) inner += '<br>'
        return `<div data-p="${i}"${bullet} style="${esc(paraStyle(p) + bulletColor)}">${inner}</div>`
    }).join('')
}

// ── Rückweg: bearbeitetes HTML → Absatztexte ─────────────────────────────

const BLOCKS = new Set(['div', 'p', 'li', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'blockquote', 'pre', 'section'])

const isEl = (n) => n.nodeType === 1
const tag = (n) => String(n.nodeName || n.tagName || '').toLowerCase()
const attrOf = (n, name) => (n.getAttribute ? n.getAttribute(name) : null)

/** Teilbäume des bearbeiteten Textfelds, je einer pro Absatz */
function collectBlocks(root) {
    const out = []
    let pending = null
    const flush = () => { if (pending) { out.push(pending); pending = null } }
    const walk = (node) => {
        for (let i = 0; i < node.childNodes.length; i++) {
            const child = node.childNodes[i]
            if (isEl(child) && BLOCKS.has(tag(child))) {
                flush()
                const hasBlockChild = Array.from(child.childNodes).some((c) => isEl(c) && BLOCKS.has(tag(c)))
                if (hasBlockChild) walk(child)
                else out.push({ el: child, nodes: Array.from(child.childNodes) })
            } else {
                if (!pending) pending = { el: null, nodes: [] }
                pending.nodes.push(child)
            }
        }
        flush()
    }
    walk(root)
    return out
}

/** Zeichen- und Umbruch-Bausteine eines Absatzes in Dokumentreihenfolge */
export function tokensOf(nodes) {
    const tokens = []
    const walk = (n) => {
        if (n.nodeType === 3) {
            const v = String(n.data ?? n.nodeValue ?? '').replace(/[\u200b\ufeff]/g, '').replace(/\u00a0/g, ' ').replace(/[\r\n]+/g, ' ')
            if (v) tokens.push({ t: 'text', v, node: n })
        } else if (isEl(n)) {
            if (tag(n) === 'br') tokens.push({ t: 'br', node: n })
            else if (attrOf(n, 'data-field') !== null && attrOf(n, 'data-field') !== '') tokens.push({ t: 'field', node: n })
            else for (let i = 0; i < n.childNodes.length; i++) walk(n.childNodes[i])
        }
    }
    for (const n of nodes) walk(n)
    // Ein abschließender Umbruch ist Platzhalter des Browsers: bei leerem Absatz oder hinter einem echten Umbruch
    const last = tokens[tokens.length - 1]
    if (last && last.t === 'br' && (tokens.length === 1 || tokens[tokens.length - 2].t === 'br')) tokens.pop()
    return tokens
}

/** Text im Modellformat (Felder = FIELD_CHAR, Umbruch = BREAK_CHAR) */
export function textOfTokens(tokens) {
    return tokens.map((t) => t.t === 'text' ? t.v : t.t === 'br' ? BREAK_CHAR : FIELD_CHAR).join('')
}

/**
 * Bearbeitetes Textfeld auslesen.
 *
 * @returns {Array<{src:number|null,text:string}>} Absätze in Reihenfolge; src = bisherige Nummer (doppelte werden zu null)
 */
export function extractParagraphs(root) {
    const used = new Set()
    return collectBlocks(root).map((block) => {
        let src = block.el ? parseInt(attrOf(block.el, 'data-p'), 10) : NaN
        if (!(src >= 0) || used.has(src)) src = null
        else used.add(src)
        return { src, text: textOfTokens(tokensOf(block.nodes)) }
    })
}

/** Absatzelemente (oder null bei losem Text) in Reihenfolge, passend zu extractParagraphs */
export function paragraphBlocks(root) {
    return collectBlocks(root)
}

/** Länge des Absatztextes im Modellformat */
export function paragraphLength(block) {
    return textOfTokens(tokensOf(block.nodes)).length
}

/**
 * Stelle im DOM zu einem Zeichenversatz im Absatz (für die Auswahl nach dem Neuzeichnen).
 *
 * @returns {{node: object, offset: number}}
 */
export function locateInParagraph(block, offset) {
    const tokens = tokensOf(block.nodes)
    let rest = offset
    for (const token of tokens) {
        if (token.t === 'text') {
            if (rest <= token.v.length) {
                // Der Textknoten kann Zeichen enthalten, die tokensOf ausgelassen hat: Versatz im Original suchen
                const data = String(token.node.data ?? token.node.nodeValue ?? '')
                let seen = 0
                for (let i = 0; i < data.length; i++) {
                    if (seen === rest) return { node: token.node, offset: i }
                    if (!/[\u200b\ufeff]/.test(data[i])) seen++
                }
                return { node: token.node, offset: data.length }
            }
            rest -= token.v.length
        } else {
            if (rest === 0) return { node: token.node.parentNode, offset: Array.prototype.indexOf.call(token.node.parentNode.childNodes, token.node) }
            rest -= 1
        }
    }
    const holder = block.el || block.nodes[0]?.parentNode
    return { node: holder, offset: holder ? holder.childNodes.length : 0 }
}
