// src/core/lib/office/text-odt.js
//
// OpenDocument-Texte (ODT) für den eingebauten Texteditor lesen und speichern.
//
// Wie bei DOCX (text-docx.js) wird geflickt statt neu geschrieben: nur im
// Editor geänderte Absätze entstehen neu, alles andere in content.xml und alle
// übrigen Teile (styles.xml mit Seitenformat, Kopf- und Fußzeilen; Bilder;
// Einstellungen) bleiben unangetastet. Braucht ein geänderter Absatz ein
// Format, das es noch nicht gibt (z.B. fett), kommt eine neue automatische
// Formatvorlage dazu — vorhandene werden nie verändert.

import { openPackage, OfficeError } from './package.js'
import { NS, kids, kid, is, descendants, attr, insertAfter } from './xml.js'
import {
    createState, addBlock, addCell, addBox, syncBoxes, newContainer, syncBlocks, syncRows, paragraphSignature,
    pushText, buildMarks, readMarks, intAttr, imageMime, lengthToMm, warningList,
} from './text-common.js'

const T = NS.text
const TABLE = NS.table
const STYLE = NS.style
const FO = NS.fo

/** Vereinbarungen am Anfang des Textkörpers: kein Inhalt, bleiben vorn stehen */
const DECLARATIONS = new Set(['forms', 'tracked-changes', 'variable-decls', 'sequence-decls', 'user-field-decls',
    'dde-connection-decls', 'alphabetical-index-auto-mark-file', 'section-source', 'dde-source'])
/** Verzeichnisse: werden von der Textverarbeitung erzeugt, bleiben geschützt */
const INDEXES = new Set(['table-of-content', 'illustration-index', 'table-index', 'object-index', 'user-index',
    'alphabetical-index', 'bibliography'])
/** Markierungen ohne eigenen Inhalt */
const ANCHORS = new Set(['bookmark', 'bookmark-start', 'bookmark-end', 'reference-mark', 'reference-mark-start',
    'reference-mark-end', 'toc-mark', 'toc-mark-start', 'toc-mark-end', 'alphabetical-index-mark',
    'alphabetical-index-mark-start', 'alphabetical-index-mark-end', 'user-index-mark', 'user-index-mark-start',
    'user-index-mark-end'])
const CHANGES = new Set(['change', 'change-start', 'change-end'])
const NUM_FORMATS = { 1: '1', a: 'a', A: 'A', i: 'i', I: 'I' }

const tAttr = (el, name) => attr(el, T, name)
const isT = (node, name) => is(node, T, name)

// ───────────────────────────── Formatvorlagen ────────────────────────────────

/** Formatvorlagen eines Vorlagen-Behälters in die Tabelle eintragen: "family/name" → Element */
function indexStyles(parent, map) {
    for (const el of kids(parent)) {
        if (is(el, STYLE, 'style')) map.set(attr(el, STYLE, 'family') + '/' + attr(el, STYLE, 'name'), el)
        else if (is(el, STYLE, 'default-style')) map.set(attr(el, STYLE, 'family') + '/', el)
        else if (is(el, T, 'list-style')) map.set('list/' + attr(el, STYLE, 'name'), el)
    }
}

/** Vorlage suchen: erst automatische des Dokuments, dann benannte */
function findStyle(ctx, family, name) {
    if (!name) return null
    const key = family + '/' + name
    if (ctx.auto.has(key)) return { el: ctx.auto.get(key), automatic: true }
    if (ctx.common.has(key)) return { el: ctx.common.get(key), automatic: false }
    return null
}

/** Vorlage samt ihren Elternvorlagen, von der Wurzel zum Blatt (zuerst die Grundeinstellung der Familie) */
function styleChain(ctx, family, name) {
    const chain = []
    for (let style = findStyle(ctx, family, name), guard = 0; style && guard < 20; guard++) {
        chain.unshift(style.el)
        style = findStyle(ctx, family, attr(style.el, STYLE, 'parent-style-name'))
    }
    const base = ctx.common.get(family + '/')
    if (base) chain.unshift(base)
    return chain
}

/** Zeicheneigenschaften einer Vorlage in props eintragen */
function applyTextProps(styleEl, props) {
    const el = kid(styleEl, STYLE, 'text-properties')
    if (!el) return
    const weight = attr(el, FO, 'font-weight')
    if (weight) props.bold = weight === 'bold' || Number(weight) >= 600
    const slant = attr(el, FO, 'font-style')
    if (slant) props.italic = slant !== 'normal'
    const underline = attr(el, STYLE, 'text-underline-style')
    if (underline) props.underline = underline !== 'none'
    const through = attr(el, STYLE, 'text-line-through-style')
    if (through) props.strike = through !== 'none'
    const size = attr(el, FO, 'font-size')
    if (/^[\d.]+pt$/.test(size || '')) props.size = size
    const color = attr(el, FO, 'color')
    if (/^#[0-9A-Fa-f]{6}$/.test(color || '')) props.color = color
    const font = attr(el, STYLE, 'font-name') || attr(el, FO, 'font-family')
    if (font) props.font = font
    const background = attr(el, FO, 'background-color')
    if (background) props.background = /^#[0-9A-Fa-f]{6}$/.test(background) ? background : null
    const position = attr(el, STYLE, 'text-position')
    if (position) props.position = position.startsWith('super') ? 'super' : (position.startsWith('sub') ? 'sub' : null)
}

/** Eigenschaften eines Absatzes aus seiner Vorlage: Ausrichtung und Abstände für die Anzeige */
function paragraphProps(ctx, styleName) {
    const cached = ctx.paraCache.get(styleName || '')
    if (cached) return cached
    const chain = styleChain(ctx, 'paragraph', styleName)
    const values = {}
    const text = {}
    for (const style of chain) {
        const el = kid(style, STYLE, 'paragraph-properties')
        if (el) {
            for (const name of ['text-align', 'margin-top', 'margin-bottom', 'margin-left', 'text-indent', 'break-before', 'break-after']) {
                const value = attr(el, FO, name)
                if (value != null) values[name] = value
            }
        }
        applyTextProps(style, text)
    }
    const align = { center: 'center', end: 'right', right: 'right', justify: 'justify' }[values['text-align']] || 'left'
    const css = []
    for (const name of ['margin-top', 'margin-bottom', 'margin-left', 'text-indent']) {
        if (/^-?[\d.]+(cm|mm|in|pt)$/.test(values[name] || '') && parseFloat(values[name]) !== 0) css.push(name + ':' + values[name])
    }
    const result = {
        align,
        css: css.join(';') || null,
        text,
        eff: { bold: !!text.bold, italic: !!text.italic, underline: !!text.underline, strike: !!text.strike },
    }
    ctx.paraCache.set(styleName || '', result)
    return result
}

/** Kennung für das Zeichenformat eines Textstücks (Kette der umschließenden text:span-Vorlagen) */
function runId(ctx, chain, paraStyle) {
    const key = (paraStyle || '') + '\u0000' + chain.join('\u0001')
    let rid = ctx.runKeys.get(key)
    if (rid !== undefined) return rid

    const props = { ...paragraphProps(ctx, paraStyle).text }
    for (const name of chain) {
        for (const style of styleChain(ctx, 'text', name)) applyTextProps(style, props)
    }
    const css = []
    if (props.size) css.push('font-size:' + props.size)
    if (props.font) css.push("font-family:'" + props.font.replace(/['\\;]/g, '') + "'")
    if (props.color) css.push('color:' + props.color)
    if (props.background) css.push('background-color:' + props.background)
    if (props.position) css.push('vertical-align:' + props.position + ';font-size:smaller')

    rid = ctx.st.runs.length
    ctx.st.runs.push({
        chain: [...chain],
        eff: { bold: !!props.bold, italic: !!props.italic, underline: !!props.underline, strike: !!props.strike },
        css: css.join(';') || null,
    })
    ctx.runKeys.set(key, rid)
    return rid
}

// ─────────────────────────────────── Lesen ───────────────────────────────────

/** Unverändert zu erhaltendes Stück ablegen; chain = umschließende Zeichenformate */
function makeAtom(ctx, el, kind, label, chain, extra = {}) {
    const aid = ctx.st.atoms.length
    ctx.st.atoms.push({ nodes: [el.cloneNode(true)], kind, chain: [...chain] })
    if (kind === 'note') ctx.counts.notes++
    else if (kind === 'comment') ctx.counts.comments++
    else if (kind === 'object') ctx.counts.objects++
    return { type: 'atom', attrs: { aid, kind, label: label || '', w: extra.w || null, h: extra.h || null } }
}

function markLink(node, link) {
    if (link) node.marks = [{ type: 'link', attrs: { hid: link.hid, href: link.href } }]
    return node
}

/** Bild in einem Zeichnungsrahmen: { bytes, mime, w, h } oder null */
function findImage(ctx, el) {
    const image = is(el, NS.draw, 'image') ? el : descendants(el, NS.draw, 'image')[0]
    const href = image ? attr(image, NS.xlink, 'href') : null
    if (!href || /^[a-z]+:/i.test(href)) return null
    const path = href.replace(/^\.\//, '')
    const mime = imageMime(path)
    const bytes = ctx.pkg.read(path)
    if (!mime || !bytes) return null
    const px = (value) => {
        const mm = lengthToMm(value)
        return mm ? Math.round(mm * 96 / 25.4) : null
    }
    return { bytes, mime, w: px(attr(el, NS.svg, 'width')), h: px(attr(el, NS.svg, 'height')) }
}

/**
 * Inhalt eines Absatzes lesen.
 *
 * @param {string[]} chain Vorlagen der umschließenden text:span, außen zuerst
 * @param {Object}   link  { hid, href } oder null
 */
function readInline(ctx, parent, paraStyle, inline, chain, link) {
    const marksFor = () => {
        const rid = runId(ctx, chain, paraStyle)
        const info = ctx.st.runs[rid]
        return buildMarks({ rid, css: info.css, ...info.eff, hid: link?.hid ?? null, href: link?.href || '' })
    }
    for (let node = parent.firstChild; node; node = node.nextSibling) {
        if (node.nodeType === 3 || node.nodeType === 4) {
            // Leerraum gilt in ODF als ein Leerzeichen; mehrere stehen als text:s in der Datei
            pushText(inline, node.data.replace(/[\t\r\n ]+/g, ' '), marksFor())
            continue
        }
        if (node.nodeType !== 1) continue
        const name = node.localName
        if (node.namespaceURI === T) {
            if (name === 'span') {
                const style = tAttr(node, 'style-name')
                readInline(ctx, node, paraStyle, inline, style ? [...chain, style] : chain, link)
                continue
            }
            if (name === 's') { pushText(inline, ' '.repeat(Number(tAttr(node, 'c')) || 1), marksFor()); continue }
            if (name === 'tab') { pushText(inline, '\t', marksFor()); continue }
            if (name === 'line-break') { inline.push(markLink({ type: 'hardBreak' }, link)); continue }
            if (name === 'soft-page-break') continue
            if (name === 'a') {
                const hid = ctx.st.links.length
                ctx.st.links.push(node.cloneNode(false))
                readInline(ctx, node, paraStyle, inline, chain, { hid, href: attr(node, NS.xlink, 'href') || '' })
                continue
            }
            if (ANCHORS.has(name)) { inline.push(markLink(makeAtom(ctx, node, 'anchor', '', chain), link)); continue }
            if (name === 'note') {
                const citation = kid(node, T, 'note-citation')
                inline.push(markLink(makeAtom(ctx, node, 'note', citation ? citation.textContent : '', chain), link))
                continue
            }
            // Felder (Seitenzahl, Datum, Verweis …) und alles übrige aus dem Text-Namensraum
            inline.push(markLink(makeAtom(ctx, node, 'field', node.textContent.slice(0, 80), chain), link))
            continue
        }
        if (node.namespaceURI === NS.office && (name === 'annotation' || name === 'annotation-end')) {
            inline.push(markLink(makeAtom(ctx, node, name === 'annotation' ? 'comment' : 'anchor', '', chain), link))
            continue
        }
        // Textrahmen: der Rahmen bleibt als Stück im Absatz stehen, sein Inhalt wird bearbeitbar
        // (als eigener Block hinter dem Absatz, siehe takeBoxes)
        const textBox = is(node, NS.draw, 'frame') ? kid(node, NS.draw, 'text-box') : null
        if (textBox) {
            const aid = ctx.st.atoms.length
            // Das Element selbst (keine Kopie): geänderter Rahmeninhalt geht mit, wenn der Absatz neu geschrieben wird
            ctx.st.atoms.push({ nodes: [node], kind: 'textbox', chain: [...chain] })
            inline.push(markLink({ type: 'atom', attrs: { aid, kind: 'textbox', label: '', w: null, h: null } }, link))
            ctx.pendingBoxes.push(textBox)
            continue
        }
        const image = node.namespaceURI === NS.draw ? findImage(ctx, node) : null
        if (image) {
            const atom = makeAtom(ctx, node, 'image', '', chain, image)
            ctx.images.set(atom.attrs.aid, { bytes: image.bytes, mime: image.mime })
            inline.push(markLink(atom, link))
            continue
        }
        inline.push(markLink(makeAtom(ctx, node, 'object', '', chain), link))
    }
}

function previewText(el) {
    return (el.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 240)
}

function readLocked(ctx, el, containerId, kind) {
    const src = addBlock(ctx.st, containerId, { type: 'locked', el, unit: el })
    if (kind === 'tracked') ctx.counts.tracked_changes++
    else ctx.counts.locked++
    return { type: 'locked', attrs: { src, kind, text: previewText(el) } }
}

/** Textrahmen, die im gerade gelesenen Absatz verankert sind, als Blöcke */
function takeBoxes(ctx) {
    const pending = ctx.pendingBoxes
    ctx.pendingBoxes = []
    return pending.map((textBox) => {
        const container = newContainer(ctx.st)
        const src = addBox(ctx.st, { el: textBox, container })
        const content = readBlocks(ctx, textBox, container, null)
        return { type: 'box', attrs: { src }, content: content.length ? content : [emptyParagraph()] }
    })
}

/** Angaben zur Liste eines Absatzes für die Anzeige */
function listInfo(ctx, list) {
    if (!list) return null
    if (!list.numbered) return { id: list.id, depth: list.depth, kind: 'none' }
    const styleEl = ctx.auto.get('list/' + list.style) || ctx.common.get('list/' + list.style)
    const level = styleEl ? kids(styleEl).find((el) => Number(tAttr(el, 'level')) === list.depth + 1) : null
    if (!level || level.localName === 'list-level-style-image') return { id: list.id, depth: list.depth, kind: 'bullet', text: '•' }
    if (level.localName === 'list-level-style-bullet') {
        const char = tAttr(level, 'bullet-char') || '•'
        return { id: list.id, depth: list.depth, kind: 'bullet', text: /[\uE000-\uF8FF]/.test(char) ? '•' : char }
    }
    const format = attr(level, STYLE, 'num-format')
    if (!format) return { id: list.id, depth: list.depth, kind: 'none' }
    return {
        id: list.id, depth: list.depth, kind: 'number', fmt: NUM_FORMATS[format] || '1',
        prefix: attr(level, STYLE, 'num-prefix') || '', suffix: attr(level, STYLE, 'num-suffix') ?? '',
        start: Number(tAttr(level, 'start-value')) || 1,
    }
}

/** Absatz oder Überschrift lesen */
function readParagraph(ctx, el, containerId, list) {
    if (descendants(el, T, 'change').length || descendants(el, T, 'change-start').length || descendants(el, T, 'change-end').length) {
        return readLocked(ctx, el, containerId, 'tracked')
    }
    const styleName = tAttr(el, 'style-name')
    const para = paragraphProps(ctx, styleName)
    const level = isT(el, 'h') ? Math.min(6, Math.max(1, Number(tAttr(el, 'outline-level')) || 1)) : 0
    const inline = []
    readInline(ctx, el, styleName, inline, [], null)

    const node = { type: 'paragraph', attrs: { src: null, align: para.align, level, list: listInfo(ctx, list), css: para.css } }
    if (inline.length) node.content = inline
    node.attrs.src = addBlock(ctx.st, containerId, {
        type: 'paragraph',
        el,
        unit: el,
        sig: paragraphSignature(node),
        align: para.align,
        level,
        styleName,
        inList: !!list,
    })
    return node
}

/** Tabelle lesen (oder als geschützten Abschnitt, wenn ihr Aufbau zu eigen ist) */
function readTable(ctx, table, containerId) {
    const rows = []
    let plain = true
    // Spaltenangaben direkt in der Tabelle (ohne Gruppen): nur dann lassen sich Spalten einfügen und löschen
    let columnsPlain = true
    let columnCount = 0
    const collect = (parent) => {
        for (const child of kids(parent)) {
            if (child.namespaceURI === TABLE) {
                const name = child.localName
                if (name === 'table-column' && parent === table) columnCount += Number(attr(child, TABLE, 'number-columns-repeated')) || 1
                else if (name.startsWith('table-column') || name === 'table-header-columns') columnsPlain = false
                if (name === 'table-row') rows.push(child)
                else if (name === 'table-header-rows' || name === 'table-rows') collect(child)
                else if (!['table-column', 'table-columns', 'table-header-columns', 'table-column-group', 'title', 'desc', 'table-source'].includes(name)) plain = false
            } else if (!(isT(child, 'soft-page-break') || is(child, NS.office, 'dde-source'))) {
                plain = false
            }
        }
    }
    collect(table)

    let spans = false
    const layout = rows.map((row) => {
        if (attr(row, TABLE, 'number-rows-repeated')) plain = false
        const cells = []
        let width = 0
        for (const child of kids(row)) {
            if (attr(child, TABLE, 'number-columns-repeated')) plain = false
            if (is(child, TABLE, 'table-cell')) {
                const colspan = Number(attr(child, TABLE, 'number-columns-spanned')) || 1
                const rowspan = Number(attr(child, TABLE, 'number-rows-spanned')) || 1
                if (colspan > 1 || rowspan > 1) spans = true
                cells.push({ el: child, colspan, rowspan })
                width++
            } else if (is(child, TABLE, 'covered-table-cell')) {
                spans = true
                width++
            } else {
                plain = false
            }
        }
        return { cells, width }
    })
    if (!rows.length || layout.some((row) => !row.cells.length || row.width !== layout[0].width)) plain = false
    if (!plain) return readLocked(ctx, table, containerId, 'table')

    const src = addBlock(ctx.st, containerId, { type: 'table', el: table, unit: table, rows: [] })
    const block = ctx.st.blocks[src]
    if (spans) ctx.counts.tables_fixed++
    block.cols = layout[0].width
    block.simple = !spans && columnsPlain && columnCount === block.cols
    const node = { type: 'table', attrs: { src, fixed: spans }, content: [] }
    rows.forEach((rowEl, index) => {
        const rowId = ctx.st.rows.length
        const row = { el: rowEl, table: src, cells: [] }
        ctx.st.rows.push(row)
        block.rows.push(rowId)
        const rowNode = { type: 'tableRow', attrs: { src: rowId }, content: [] }
        for (const cell of layout[index].cells) {
            const container = newContainer(ctx.st)
            const record = { el: cell.el, container, row: rowId, col: row.cells.length }
            row.cells.push(record)
            const content = readBlocks(ctx, cell.el, container, null)
            rowNode.content.push({
                type: 'tableCell',
                attrs: { src: addCell(ctx.st, record), colspan: cell.colspan, rowspan: cell.rowspan, colwidth: null, css: null },
                // Leere Zelle: Platzhalter-Absatz, der erst beim Tippen in die Datei kommt
                content: content.length ? content : [emptyParagraph()],
            })
        }
        node.content.push(rowNode)
    })
    return node
}

/** Platzhalter für einen Behälter ohne Absatz (src −1: gehört zu keinem Absatz der Datei) */
function emptyParagraph() {
    return { type: 'paragraph', attrs: { src: -1, align: 'left', level: 0, list: null, css: null } }
}

/**
 * Blöcke eines Elements lesen. Listen und Bereiche werden durchschritten: ihre
 * Absätze erscheinen im Editor als gewöhnliche Folge.
 *
 * @param {Object|null} list { id, style, depth, numbered } der umgebenden Liste
 */
function readBlocks(ctx, parent, containerId, list) {
    const blocks = []
    for (const child of kids(parent)) {
        const name = child.localName
        if (child.namespaceURI === T) {
            if (name === 'p' || name === 'h') {
                blocks.push(readParagraph(ctx, child, containerId, list))
                if (ctx.pendingBoxes.length) blocks.push(...takeBoxes(ctx))
                // Weitere Absätze desselben Listenpunkts tragen kein Zeichen mehr
                if (list) list = { ...list, numbered: false }
                continue
            }
            if (name === 'list') {
                const style = tAttr(child, 'style-name') || list?.style || ''
                let id = list?.id
                if (!list) {
                    const continued = tAttr(child, 'continue-numbering') === 'true' || tAttr(child, 'continue-list')
                    id = continued && ctx.lastListId.has(style) ? ctx.lastListId.get(style) : 'L' + (ctx.listCounter++)
                    ctx.lastListId.set(style, id)
                }
                const depth = list ? list.depth + 1 : 0
                for (const item of kids(child)) {
                    if (isT(item, 'list-item') || isT(item, 'list-header')) {
                        blocks.push(...readBlocks(ctx, item, containerId, { id, style, depth, numbered: isT(item, 'list-item') }))
                    }
                }
                continue
            }
            if (name === 'section') { blocks.push(...readBlocks(ctx, child, containerId, null)); continue }
            if (name === 'soft-page-break' || DECLARATIONS.has(name) || CHANGES.has(name)) continue
            blocks.push(readLocked(ctx, child, containerId, INDEXES.has(name) ? 'toc' : 'object'))
            continue
        }
        if (is(child, TABLE, 'table')) { blocks.push(readTable(ctx, child, containerId)); continue }
        if (child.namespaceURI === NS.office && DECLARATIONS.has(name)) continue
        blocks.push(readLocked(ctx, child, containerId, 'object'))
    }
    return blocks
}

/** Seitenformat aus styles.xml (erste Seitenvorlage) in Millimetern */
function readPage(ctx, stylesDoc) {
    const page = { width: 210, height: 297, marginTop: 20, marginBottom: 20, marginLeft: 20, marginRight: 20 }
    if (!stylesDoc) return page
    const root = stylesDoc.documentElement
    const masters = kids(kid(root, NS.office, 'master-styles'), STYLE, 'master-page')
    const master = masters.find((el) => attr(el, STYLE, 'name') === 'Standard') || masters[0]
    if (!master) return page
    if (kid(master, STYLE, 'header') || kid(master, STYLE, 'footer')) ctx.counts.header_footer = 1
    const layoutName = attr(master, STYLE, 'page-layout-name')
    const layout = kids(kid(root, NS.office, 'automatic-styles'), STYLE, 'page-layout').find((el) => attr(el, STYLE, 'name') === layoutName)
    const props = kid(layout, STYLE, 'page-layout-properties')
    if (!props) return page
    const read = (name, key) => {
        const mm = lengthToMm(attr(props, FO, name))
        if (mm != null) page[key] = Math.round(mm * 10) / 10
    }
    read('page-width', 'width')
    read('page-height', 'height')
    const all = lengthToMm(attr(props, FO, 'margin'))
    if (all != null) page.marginTop = page.marginBottom = page.marginLeft = page.marginRight = Math.round(all * 10) / 10
    read('margin-top', 'marginTop')
    read('margin-bottom', 'marginBottom')
    read('margin-left', 'marginLeft')
    read('margin-right', 'marginRight')
    return page
}

/** Dokument öffnen und vollständig einlesen */
function readOdt(bytes) {
    const pkg = openPackage(bytes)
    const doc = pkg.readXml('content.xml')
    const root = doc?.documentElement
    const text = root ? kid(kid(root, NS.office, 'body'), NS.office, 'text') : null
    if (!text) throw new OfficeError('not_odt', 'Kein OpenDocument-Text: der Textkörper fehlt')

    const ctx = {
        pkg, doc, root, text,
        st: createState(),
        /** Textrahmen des Absatzes, der gerade gelesen wird */
        pendingBoxes: [],
        auto: new Map(),
        common: new Map(),
        paraCache: new Map(),
        runKeys: new Map(),
        images: new Map(),
        derived: new Map(),
        counts: { tracked_changes: 0, locked: 0, header_footer: 0, notes: 0, comments: 0, objects: 0, tables_fixed: 0 },
        listCounter: 0,
        lastListId: new Map(),
    }
    ctx.autoStyles = kid(root, NS.office, 'automatic-styles')
    if (ctx.autoStyles) indexStyles(ctx.autoStyles, ctx.auto)
    const stylesDoc = pkg.readXml('styles.xml')
    if (stylesDoc) {
        const common = kid(stylesDoc.documentElement, NS.office, 'styles')
        if (common) indexStyles(common, ctx.common)
    }

    const content = readBlocks(ctx, text, 'body', null)
    if (!content.length) content.push(emptyParagraph())

    // Überschriftsebenen, für die das Dokument eine Vorlage mitbringt
    ctx.headings = {}
    for (const [key, el] of ctx.common) {
        if (!key.startsWith('paragraph/')) continue
        const name = key.slice('paragraph/'.length)
        const byName = /^Heading_20_([1-6])$/.exec(name)
        const level = byName ? Number(byName[1]) : Number(attr(el, STYLE, 'default-outline-level')) || 0
        if (level >= 1 && level <= 6 && (byName || !ctx.headings[level])) ctx.headings[level] = name
    }
    ctx.bodyStyle = ['Text_20_body', 'Standard'].find((name) => ctx.common.has('paragraph/' + name)) || null

    const page = readPage(ctx, stylesDoc)
    ctx.textWidthMm = Math.max(30, page.width - page.marginLeft - page.marginRight)
    return {
        ctx,
        content: { type: 'doc', content },
        page,
        headingLevels: Object.keys(ctx.headings).map(Number).sort(),
        warnings: warningList(ctx.counts),
    }
}

// ───────────────────────────────── Schreiben ─────────────────────────────────

function el(ctx, ns, qname, attrs = []) {
    const node = ctx.doc.createElementNS(ns, qname)
    for (const [attrNs, attrName, value] of attrs) node.setAttributeNS(attrNs, attrName, String(value))
    return node
}

/** Behälter für automatische Formatvorlagen (anlegen, falls das Dokument keinen hat) */
function autoStylesEl(ctx) {
    if (!ctx.autoStyles) {
        ctx.autoStyles = el(ctx, NS.office, 'office:automatic-styles')
        ctx.root.insertBefore(ctx.autoStyles, kid(ctx.root, NS.office, 'body'))
    }
    return ctx.autoStyles
}

/** Freier Name für eine neue automatische Vorlage */
function freeStyleName(ctx, family, prefix) {
    for (let n = 1; ; n++) {
        const name = prefix + n
        if (!ctx.auto.has(family + '/' + name) && !ctx.common.has(family + '/' + name)) return name
    }
}

/**
 * Neue automatische Vorlage auf Grundlage einer vorhandenen: eine automatische
 * wird kopiert, eine benannte wird zur Elternvorlage.
 */
function deriveStyle(ctx, family, baseName, prefix) {
    const name = freeStyleName(ctx, family, prefix)
    const base = findStyle(ctx, family, baseName)
    let style
    if (base && base.automatic) {
        style = base.el.cloneNode(true)
    } else {
        style = el(ctx, STYLE, 'style:style', [[STYLE, 'style:family', family]])
        if (base) style.setAttributeNS(STYLE, 'style:parent-style-name', baseName)
    }
    style.setAttributeNS(STYLE, 'style:name', name)
    autoStylesEl(ctx).appendChild(style)
    ctx.auto.set(family + '/' + name, style)
    return { name, style }
}

/** Eigenschaften-Element einer Vorlage holen oder an der richtigen Stelle anlegen */
function propsEl(ctx, style, kind) {
    let props = kid(style, STYLE, kind)
    if (!props) {
        props = el(ctx, STYLE, 'style:' + kind)
        // Absatzeigenschaften stehen vor den Zeicheneigenschaften
        const before = kind === 'paragraph-properties' ? kid(style, STYLE, 'text-properties') : null
        style.insertBefore(props, before)
    }
    return props
}

/** Zeichenvorlage, die sich von der Vorlage `base` nur in fett/kursiv/unterstrichen/durchgestrichen unterscheidet */
function textStyleFor(ctx, base, changes) {
    const key = 'text\u0000' + (base || '') + '\u0000' + JSON.stringify(changes)
    if (ctx.derived.has(key)) return ctx.derived.get(key)
    const { name, style } = deriveStyle(ctx, 'text', base, 'T_oserp')
    const props = propsEl(ctx, style, 'text-properties')
    if ('bold' in changes) {
        for (const [ns, attrName] of [[FO, 'fo:font-weight'], [STYLE, 'style:font-weight-asian'], [STYLE, 'style:font-weight-complex']]) {
            props.setAttributeNS(ns, attrName, changes.bold ? 'bold' : 'normal')
        }
    }
    if ('italic' in changes) {
        for (const [ns, attrName] of [[FO, 'fo:font-style'], [STYLE, 'style:font-style-asian'], [STYLE, 'style:font-style-complex']]) {
            props.setAttributeNS(ns, attrName, changes.italic ? 'italic' : 'normal')
        }
    }
    if ('underline' in changes) {
        props.setAttributeNS(STYLE, 'style:text-underline-style', changes.underline ? 'solid' : 'none')
        if (changes.underline) {
            props.setAttributeNS(STYLE, 'style:text-underline-width', 'auto')
            props.setAttributeNS(STYLE, 'style:text-underline-color', 'font-color')
        }
    }
    if ('strike' in changes) {
        props.setAttributeNS(STYLE, 'style:text-line-through-style', changes.strike ? 'solid' : 'none')
    }
    ctx.derived.set(key, name)
    return name
}

/**
 * Absatzvorlage für einen neu geschriebenen Absatz.
 *
 * @param {string|null} base    Vorlage des Absatzes, aus dem er stammt
 * @param {string|null} align   neue Ausrichtung oder null (unverändert)
 * @param {boolean}     noBreak Seitenwechsel der Vorlage nicht übernehmen (neue Absätze)
 */
function paragraphStyleFor(ctx, base, align, noBreak) {
    const found = findStyle(ctx, 'paragraph', base)
    const paraProps = found ? kid(found.el, STYLE, 'paragraph-properties') : null
    const breaks = !!found && found.automatic && (
        !!attr(found.el, STYLE, 'master-page-name')
        || ['break-before', 'break-after'].some((name) => (attr(paraProps, FO, name) || 'auto') !== 'auto')
    )
    const dropBreak = noBreak && breaks
    if (!align && !dropBreak) return base

    const key = 'paragraph\u0000' + (base || '') + '\u0000' + (align || '') + '\u0000' + dropBreak
    if (ctx.derived.has(key)) return ctx.derived.get(key)
    const { name, style } = deriveStyle(ctx, 'paragraph', base, 'P_oserp')
    if (dropBreak) {
        style.removeAttributeNS(STYLE, 'master-page-name')
        const props = kid(style, STYLE, 'paragraph-properties')
        if (props) {
            props.removeAttributeNS(FO, 'break-before')
            props.removeAttributeNS(FO, 'break-after')
            props.removeAttributeNS(STYLE, 'page-number')
        }
    }
    if (align) {
        const props = propsEl(ctx, style, 'paragraph-properties')
        props.setAttributeNS(FO, 'fo:text-align', { left: 'start', center: 'center', right: 'end', justify: 'justify' }[align])
        if (align !== 'justify') props.setAttributeNS(STYLE, 'style:justify-single-word', 'false')
    }
    ctx.derived.set(key, name)
    return name
}

/**
 * Text in ein Element schreiben. Ein einzelnes Leerzeichen steht wörtlich da;
 * weitere in Folge und eines am Absatzanfang als text:s, Tabulatoren als text:tab.
 */
function writeText(ctx, parent, text, state) {
    let buffer = ''
    let spaces = 0
    const flushText = () => {
        if (buffer) parent.appendChild(ctx.doc.createTextNode(buffer))
        buffer = ''
    }
    const flushSpaces = () => {
        if (!spaces) return
        flushText()
        const s = el(ctx, T, 'text:s')
        if (spaces > 1) s.setAttributeNS(T, 'text:c', String(spaces))
        parent.appendChild(s)
        spaces = 0
    }
    for (const char of text) {
        if (char === ' ') {
            if (state.afterSpace) spaces++
            else { buffer += ' '; state.afterSpace = true }
        } else if (char === '\t') {
            flushSpaces()
            flushText()
            parent.appendChild(el(ctx, T, 'text:tab'))
            state.afterSpace = false
        } else {
            flushSpaces()
            buffer += char === '\n' || char === '\r' ? ' ' : char
            state.afterSpace = false
        }
    }
    flushSpaces()
    flushText()
}

/** Verschachtelte text:span für eine Kette von Zeichenvorlagen; liefert das innerste Element */
function openSpans(ctx, parent, chain) {
    let target = parent
    for (const name of chain) {
        const span = el(ctx, T, 'text:span', [[T, 'text:style-name', name]])
        target.appendChild(span)
        target = span
    }
    return target
}

/** Absatz aus dem Editor als text:p oder text:h schreiben */
function writeParagraph(ctx, node, tpl, isNew) {
    const level = node.attrs?.level || 0
    const align = node.attrs?.align || 'left'
    const tplLevel = tpl?.level || 0
    let styleName = tpl?.styleName || null

    // Wechsel zwischen Absatz und Überschrift: Vorlage der neuen Art, soweit das Dokument sie hat
    if (level !== tplLevel) {
        if (level && ctx.headings[level]) styleName = ctx.headings[level]
        else if (!level) styleName = ctx.bodyStyle
    }
    const base = paragraphProps(ctx, styleName)
    styleName = paragraphStyleFor(ctx, styleName, align !== base.align ? align : null, isNew)

    let p
    if (tpl && (level > 0) === (tplLevel > 0) && !isNew) {
        p = tpl.el.cloneNode(false)
    } else {
        p = el(ctx, T, level ? 'text:h' : 'text:p')
    }
    if (styleName) p.setAttributeNS(T, 'text:style-name', styleName)
    else p.removeAttributeNS(T, 'style-name')
    if (level) p.setAttributeNS(T, 'text:outline-level', String(level))

    const paraEff = paragraphProps(ctx, styleName).eff
    const state = { afterSpace: true }
    let parent = p
    let openLink = null
    for (const item of node.content || []) {
        const marks = readMarks(item)
        if (marks.hid !== openLink) {
            openLink = marks.hid
            parent = p
            if (openLink != null && ctx.st.links[openLink]) {
                parent = ctx.st.links[openLink].cloneNode(false)
                p.appendChild(parent)
            }
        }
        if (item.type === 'text') {
            const info = marks.rid != null ? ctx.st.runs[marks.rid] : null
            const chain = info ? [...info.chain] : []
            const eff = info ? info.eff : paraEff
            const changes = {}
            for (const key of ['bold', 'italic', 'underline', 'strike']) {
                if (marks[key] !== eff[key]) changes[key] = marks[key]
            }
            if (Object.keys(changes).length) {
                // Innerste Vorlage durch eine abgeleitete ersetzen (oder eine neue anlegen)
                const inner = chain.pop() || null
                chain.push(textStyleFor(ctx, inner, changes))
            }
            writeText(ctx, openSpans(ctx, parent, chain), item.text, state)
        } else if (item.type === 'hardBreak') {
            parent.appendChild(el(ctx, T, 'text:line-break'))
            state.afterSpace = true
        } else if (item.type === 'atom') {
            const aid = intAttr(item, 'aid')
            const atom = aid != null ? ctx.st.atoms[aid] : null
            if (!atom) continue
            if (['anchor', 'note', 'comment'].includes(atom.kind)) {
                if (ctx.st.emittedAnchors.has(aid)) continue
                ctx.st.emittedAnchors.add(aid)
            }
            const target = openSpans(ctx, parent, atom.chain)
            for (const original of atom.nodes) target.appendChild(original.cloneNode(true))
            state.afterSpace = false
        }
    }
    return p
}

const isListPart = (node) => isT(node, 'list') || isT(node, 'list-item') || isT(node, 'list-header')

/** Äußerstes Element, das nur wegen einer Liste um den Block liegt (oder der Block selbst) */
function topUnit(node) {
    while (node.parentNode && isListPart(node.parentNode)) node = node.parentNode
    return node
}

/** Erste Stelle für Inhalt in einem Behälter: hinter den Vereinbarungen */
function insertFirst(containerEl, node) {
    const first = kids(containerEl).find((child) => !((child.namespaceURI === T || child.namespaceURI === NS.office) && DECLARATIONS.has(child.localName)))
    if (first) containerEl.insertBefore(node, first)
    else containerEl.appendChild(node)
}

/** Block aushängen; leer gewordene Listenpunkte und Listen verschwinden mit */
function detach(node) {
    let parent = node.parentNode
    if (!parent) return
    parent.removeChild(node)
    while (parent && isListPart(parent) && !kids(parent).length) {
        const up = parent.parentNode
        if (up) up.removeChild(parent)
        parent = up
    }
}

function odtAdapter(ctx) {
    const ad = {
        paragraph: (node, tpl, st, isNew) => writeParagraph(ctx, node, tpl, isNew),

        insert(node, tpl, cursor, containerEl) {
            const tplItem = tpl && tpl.inList && tpl.el.parentNode && (isT(tpl.el.parentNode, 'list-item') || isT(tpl.el.parentNode, 'list-header'))
                ? tpl.el.parentNode : null
            if (tplItem && tplItem.parentNode) {
                // Neuer Listenpunkt: in dieselbe Liste hinter den Punkt, in dem der Cursor steht …
                const list = tplItem.parentNode
                for (let probe = cursor; probe && probe !== containerEl; probe = probe.parentNode) {
                    if (probe.parentNode === list) {
                        const item = el(ctx, T, 'text:list-item')
                        item.appendChild(node)
                        insertAfter(item, probe)
                        return node
                    }
                }
                // … sonst eine eigene Liste gleicher Art, die die Zählung fortsetzt
                const chain = []
                for (let probe = list; probe && isListPart(probe); probe = probe.parentNode) {
                    if (isT(probe, 'list')) chain.unshift(probe)
                }
                let outer = null
                let target = null
                for (const original of chain) {
                    const shell = original.cloneNode(false)
                    shell.removeAttributeNS(NS.xml, 'id')
                    const item = el(ctx, T, 'text:list-item')
                    shell.appendChild(item)
                    if (target) target.appendChild(shell)
                    else {
                        shell.setAttributeNS(T, 'text:continue-numbering', 'true')
                        outer = shell
                    }
                    target = item
                }
                target.appendChild(node)
                if (cursor) insertAfter(outer, topUnit(cursor))
                else insertFirst(containerEl, outer)
                return node
            }
            if (cursor) insertAfter(node, topUnit(cursor))
            else insertFirst(containerEl, node)
            return node
        },

        move(block, cursor, containerEl) {
            // Listenabsätze nehmen ihre Listenart mit: die Vorlage ist der Block selbst, solange er noch hängt
            const tplItem = block.inList ? block.el.parentNode : null
            const list = tplItem ? tplItem.parentNode : null
            if (!list) {
                detach(block.el)
                return ad.insert(block.el, null, cursor, containerEl)
            }
            const shells = []
            for (let probe = list; probe && isListPart(probe); probe = probe.parentNode) {
                if (isT(probe, 'list')) shells.unshift(probe.cloneNode(false))
            }
            detach(block.el)
            let outer = null
            let target = null
            for (const shell of shells) {
                shell.removeAttributeNS(NS.xml, 'id')
                const item = el(ctx, T, 'text:list-item')
                shell.appendChild(item)
                if (target) target.appendChild(shell)
                else outer = shell
                target = item
            }
            target.appendChild(block.el)
            if (cursor) insertAfter(outer, topUnit(cursor))
            else insertFirst(containerEl, outer)
            return block.el
        },

        remove(block) {
            detach(block.el)
        },

        syncTable: (block, node, st) => syncRows(block, node, st, ad),

        newRow(rowNode, tplRow, st) {
            const cells = rowNode.content || []
            const row = tplRow ? tplRow.el.cloneNode(false) : el(ctx, TABLE, 'table:table-row')
            const fill = (cellEl, cellNode, tplCell) => {
                const fallback = tplCell
                    ? (st.containers.get(tplCell.container) || []).map((src) => st.blocks[src]).find((block) => block.type === 'paragraph')
                    : null
                syncBlocks(cellEl, newContainer(st), cellNode.content, st, ad, { fallback })
            }
            if (tplRow) {
                // Aufbau der Vorlagezeile übernehmen, auch ihre überdeckten Zellen
                let index = 0
                for (const child of kids(tplRow.el)) {
                    const copy = child.cloneNode(false)
                    if (is(child, TABLE, 'table-cell')) {
                        copy.removeAttributeNS(TABLE, 'number-rows-spanned')
                        const tplCell = tplRow.cells.find((cell) => cell.el === child)
                        if (cells[index]) fill(copy, cells[index], tplCell)
                        index++
                    }
                    row.appendChild(copy)
                }
            } else {
                for (const cellNode of cells) {
                    const cell = el(ctx, TABLE, 'table:table-cell', [[NS.office, 'office:value-type', 'string']])
                    if (ctx.newCellStyle) cell.setAttributeNS(TABLE, 'table:style-name', ctx.newCellStyle)
                    fill(cell, cellNode, null)
                    row.appendChild(cell)
                }
            }
            return row
        },

        insertRow(rowEl, cursor, block) {
            if (rowEl.parentNode) rowEl.parentNode.removeChild(rowEl)
            if (cursor) {
                insertAfter(rowEl, cursor)
                return
            }
            const first = block.rows.map((id) => ctx.st.rows[id].el).find((candidate) => candidate.parentNode)
            if (first) first.parentNode.insertBefore(rowEl, first)
            else block.el.appendChild(rowEl)
        },

        removeRow(row) {
            if (row.el.parentNode) row.el.parentNode.removeChild(row.el)
        },

        /** Zelle neu schreiben; sie übernimmt die Zellvorlage (Rahmen, Füllung) der Vorlagezelle, nicht ihren Wert */
        newCell(cellNode, tplCell, st) {
            let cell
            if (tplCell) {
                cell = tplCell.el.cloneNode(false)
                for (const name of ['number-rows-spanned', 'number-columns-spanned', 'formula']) cell.removeAttributeNS(TABLE, name)
                for (const name of ['value', 'date-value', 'time-value', 'boolean-value', 'string-value', 'currency']) cell.removeAttributeNS(NS.office, name)
                cell.removeAttributeNS(NS.xml, 'id')
                cell.setAttributeNS(NS.office, 'office:value-type', 'string')
            } else {
                cell = el(ctx, TABLE, 'table:table-cell', [[NS.office, 'office:value-type', 'string']])
                if (ctx.newCellStyle) cell.setAttributeNS(TABLE, 'table:style-name', ctx.newCellStyle)
            }
            const fallback = tplCell
                ? (st.containers.get(tplCell.container) || []).map((src) => st.blocks[src]).find((block) => block.type === 'paragraph')
                : null
            const container = newContainer(st)
            syncBlocks(cell, container, cellNode.content, st, ad, { fallback })
            return { el: cell, container }
        },

        insertCell(cellEl, cursor, row) {
            if (cursor) {
                insertAfter(cellEl, cursor)
                return
            }
            const first = kids(row.el).find((child) => is(child, TABLE, 'table-cell'))
            if (first) row.el.insertBefore(cellEl, first)
            else row.el.appendChild(cellEl)
        },

        removeCell(cell) {
            detach(cell.el)
        },

        /**
         * Spaltenangaben nach dem Einfügen/Löschen von Spalten: eine neue Spalte
         * übernimmt die Angaben ihrer Nachbarin; die Breiten werden so gestaucht oder
         * gestreckt, dass die Tabelle so breit bleibt wie vorher. Bestehende
         * Spaltenvorlagen bleiben unberührt — geänderte Breiten stehen in abgeleiteten.
         */
        syncColumns(block, map) {
            const table = block.el
            const defs = kids(table).filter((child) => is(child, TABLE, 'table-column'))
            if (!defs.length) return
            // Je Spalte eine eigene Angabe (Wiederholungen auflösen)
            const before = []
            for (const def of defs) {
                const repeat = Number(attr(def, TABLE, 'number-columns-repeated')) || 1
                for (let i = 0; i < repeat; i++) before.push(def)
            }
            const widthOf = (def) => {
                const style = findStyle(ctx, 'table-column', attr(def, TABLE, 'style-name'))
                const props = style ? kid(style.el, STYLE, 'table-column-properties') : null
                const mm = props ? lengthToMm(attr(props, STYLE, 'column-width')) : null
                const rel = props ? parseFloat(attr(props, STYLE, 'rel-column-width')) : NaN
                return { mm: mm > 0 ? mm : null, rel: rel > 0 ? rel : null }
            }
            const source = map.map((col, index) => {
                if (col != null) return before[col]
                const left = map.slice(0, index).reverse().find((c) => c != null)
                const right = map.slice(index + 1).find((c) => c != null)
                return before[left ?? right ?? 0]
            })
            const sum = (list, key) => list.reduce((total, def) => total + (widthOf(def)[key] || 0), 0)
            const mmFactor = sum(source, 'mm') > 0 ? sum(before, 'mm') / sum(source, 'mm') : 1
            const relFactor = sum(source, 'rel') > 0 ? sum(before, 'rel') / sum(source, 'rel') : 1

            const derived = new Map()
            const styleFor = (def) => {
                const base = attr(def, TABLE, 'style-name')
                const { mm, rel } = widthOf(def)
                if (!base || (mm == null && rel == null) || (Math.abs(mmFactor - 1) < 1e-9 && Math.abs(relFactor - 1) < 1e-9)) return base
                if (!derived.has(base)) {
                    const { name, style } = deriveStyle(ctx, 'table-column', base, 'Tabelle_oserp_Spalte')
                    const props = propsEl(ctx, style, 'table-column-properties')
                    if (mm != null) props.setAttributeNS(STYLE, 'style:column-width', Math.round(mm * mmFactor * 100) / 1000 + 'cm')
                    if (rel != null) props.setAttributeNS(STYLE, 'style:rel-column-width', Math.max(1, Math.round(rel * relFactor)) + '*')
                    derived.set(base, name)
                }
                return derived.get(base)
            }

            const anchor = defs[defs.length - 1].nextSibling
            for (const def of source) {
                const column = def.cloneNode(false)
                column.removeAttributeNS(TABLE, 'number-columns-repeated')
                column.removeAttributeNS(NS.xml, 'id')
                const styleName = styleFor(def)
                if (styleName) column.setAttributeNS(TABLE, 'table:style-name', styleName)
                table.insertBefore(column, anchor)
            }
            for (const def of defs) detach(def)
        },

        newTable(node, tplBlock, st) {
            const rows = node.content || []
            const cols = Math.max(1, ...rows.map((row) => (row.content || []).length))
            if (tplBlock) {
                const table = tplBlock.el.cloneNode(false)
                table.removeAttributeNS(NS.xml, 'id')
                table.setAttributeNS(TABLE, 'table:name', freeTableName(ctx))
                for (const child of kids(tplBlock.el)) {
                    if (child.namespaceURI === TABLE && child.localName.startsWith('table-column')) table.appendChild(child.cloneNode(true))
                }
                rows.forEach((rowNode, index) => {
                    table.appendChild(ad.newRow(rowNode, st.rows[tplBlock.rows[Math.min(index, tplBlock.rows.length - 1)]], st))
                })
                return table
            }
            // Schlichte Tabelle über die Textbreite mit dünnen Linien
            const name = freeTableName(ctx)
            const tableStyle = deriveStyle(ctx, 'table', null, 'Tabelle_oserp')
            const tableProps = propsEl(ctx, tableStyle.style, 'table-properties')
            tableProps.setAttributeNS(STYLE, 'style:width', Math.round(ctx.textWidthMm * 100) / 1000 + 'cm')
            tableProps.setAttributeNS(TABLE, 'table:align', 'margins')
            const columnStyle = deriveStyle(ctx, 'table-column', null, 'Tabelle_oserp_Spalte')
            propsEl(ctx, columnStyle.style, 'table-column-properties')
                .setAttributeNS(STYLE, 'style:column-width', Math.round(ctx.textWidthMm / cols * 100) / 1000 + 'cm')
            const cellStyle = deriveStyle(ctx, 'table-cell', null, 'Tabelle_oserp_Zelle')
            const cellProps = propsEl(ctx, cellStyle.style, 'table-cell-properties')
            cellProps.setAttributeNS(FO, 'fo:padding', '0.097cm')
            cellProps.setAttributeNS(FO, 'fo:border', '0.5pt solid #000000')

            const table = el(ctx, TABLE, 'table:table', [[TABLE, 'table:name', name], [TABLE, 'table:style-name', tableStyle.name]])
            const column = el(ctx, TABLE, 'table:table-column', [[TABLE, 'table:style-name', columnStyle.name]])
            if (cols > 1) column.setAttributeNS(TABLE, 'table:number-columns-repeated', String(cols))
            table.appendChild(column)
            ctx.newCellStyle = cellStyle.name
            for (const rowNode of rows) table.appendChild(ad.newRow(rowNode, null, st))
            ctx.newCellStyle = null
            return table
        },
    }
    return ad
}

/** Freier Tabellenname (Tabellennamen sind im Dokument eindeutig) */
function freeTableName(ctx) {
    if (!ctx.tableNames) {
        ctx.tableNames = new Set(descendants(ctx.text, TABLE, 'table').map((table) => attr(table, TABLE, 'name')))
    }
    for (let n = 1; ; n++) {
        const name = 'Tabelle' + n
        if (!ctx.tableNames.has(name)) {
            ctx.tableNames.add(name)
            return name
        }
    }
}

// ─────────────────────────────── Schnittstelle ───────────────────────────────

/**
 * OpenDocument-Text für den Editor öffnen.
 *
 * @param {Uint8Array} bytes Inhalt der Datei
 * @returns {Object} wie loadDocx (text-docx.js): format, content, page, headingLevels, images, warnings, save(editorDoc)
 */
export function loadOdt(bytes) {
    const loaded = readOdt(bytes)
    return {
        format: 'odt',
        content: loaded.content,
        page: loaded.page,
        headingLevels: loaded.headingLevels,
        images: loaded.ctx.images,
        warnings: loaded.warnings,
        /** Stand des Editors in die Datei schreiben; geht immer vom geladenen Original aus */
        save(editorDoc) {
            const { ctx } = readOdt(bytes)
            const ad = odtAdapter(ctx)
            syncBoxes(editorDoc?.content || [], ctx.st, ad)
            syncBlocks(ctx.text, 'body', editorDoc?.content || [], ctx.st, ad)
            if (ctx.st.dirty) ctx.pkg.markXmlChanged('content.xml')
            return ctx.pkg.save()
        },
    }
}
