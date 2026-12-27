// src/core/lib/office/text-schema.js
//
// Tiptap-Schema des eingebauten Texteditors (DOCX, ODT).
//
// Das Schema bildet nicht „HTML" ab, sondern genau das, was text-docx.js und
// text-odt.js aus der Datei lesen und wieder zurückschreiben können:
//
//   paragraph  Absatz oder Überschrift (level), merkt sich mit src, aus welchem
//              Absatz der Datei er stammt
//   run        Zeichenformat eines Textstücks der Datei (rid) — neu getippter
//              Text erbt es und sieht darum aus wie der Text daneben
//   atom       Stück, das der Editor nicht versteht, aber unverändert erhält
//              (Bild, Feld, Fußnote, Lesezeichen …)
//   locked     ganzer Abschnitt, der unverändert erhalten bleibt
//              (Inhaltsverzeichnis, Änderungsverfolgung …)
//   table      Tabelle mit festen Spalten
//
// Läuft ohne Browser (Tests bauen das Schema mit getSchema und prüfen damit,
// dass die gelesenen Dokumente dazu passen).

import { Node, Mark, Extension, mergeAttributes, getSchema } from '@tiptap/core'
import StarterKit from '@tiptap/starter-kit'
import { Table, TableRow, TableCell } from '@tiptap/extension-table'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'

const ALIGNMENTS = ['left', 'center', 'right', 'justify']

/** Zahl in Buchstaben (a, b … z, aa) */
function toLetters(n) {
    let out = ''
    while (n > 0) {
        n--
        out = String.fromCharCode(97 + (n % 26)) + out
        n = Math.floor(n / 26)
    }
    return out
}

/** Zahl in römische Ziffern */
function toRoman(n) {
    const steps = [[1000, 'm'], [900, 'cm'], [500, 'd'], [400, 'cd'], [100, 'c'], [90, 'xc'], [50, 'l'], [40, 'xl'], [10, 'x'], [9, 'ix'], [5, 'v'], [4, 'iv'], [1, 'i']]
    let out = ''
    for (const [value, sign] of steps) {
        while (n >= value) { out += sign; n -= value }
    }
    return out
}

/** Zähler im Zahlenformat der Liste (1, a, A, i, I) */
export function formatCounter(n, fmt) {
    if (fmt === 'a') return toLetters(n)
    if (fmt === 'A') return toLetters(n).toUpperCase()
    if (fmt === 'i') return toRoman(n)
    if (fmt === 'I') return toRoman(n).toUpperCase()
    return String(n)
}

/**
 * Aufzählungszeichen und Nummern aller Listenabsätze des Dokuments.
 * Gezählt wird je Liste (list.id) und Ebene; eine höhere Ebene setzt die
 * tieferen zurück.
 *
 * @param {Function} eachParagraph ruft (callback) für jeden Absatz in Dokumentreihenfolge mit (list, key) auf
 * @returns {Map} key → Text des Zeichens
 */
export function listMarkers(eachParagraph) {
    const counters = new Map()
    const markers = new Map()
    eachParagraph((list, key) => {
        if (!list || list.kind === 'none') return
        const depth = list.depth || 0
        if (list.kind === 'bullet') {
            markers.set(key, list.text || '•')
            return
        }
        const id = String(list.id ?? '')
        if (!counters.has(id)) counters.set(id, [])
        const levels = counters.get(id)
        levels[depth] = (levels[depth] || (list.start || 1) - 1) + 1
        levels.length = depth + 1
        // Vorlage wie "%1.%2." (Word) — sonst Nummer mit Vor- und Nachsatz
        const text = list.text && list.text.includes('%')
            ? list.text.replace(/%(\d)/g, (m, level) => formatCounter(levels[level - 1] || 1, (list.fmts && list.fmts[level - 1]) || list.fmt))
            : (list.prefix || '') + formatCounter(levels[depth], list.fmt) + (list.suffix ?? '.')
        markers.set(key, text)
    })
    return markers
}

/**
 * Erweiterungen für den Texteditor.
 *
 * @param {Object}   options
 * @param {string}   options.token      Kennung des geöffneten Dokuments: Herkunftsangaben (src, rid …) gelten nur innerhalb desselben Dokuments, z.B. beim Einfügen aus der Zwischenablage
 * @param {Function} options.lockedLabel (kind) → Beschriftung eines geschützten Abschnitts
 * @param {Function} options.imageUrl    (aid) → Adresse des Bildes oder null
 * @param {Function} options.atomLabel   (kind, label) → Beschriftung eines erhaltenen Stücks (Feld, Fußnote, Objekt …)
 */
export function createTextExtensions(options = {}) {
    const token = options.token || 'doc'
    const lockedLabel = options.lockedLabel || ((kind) => kind)
    const imageUrl = options.imageUrl || (() => null)
    const atomLabel = options.atomLabel || ((kind, label) => label || '')

    /** Herkunftsangabe für die Zwischenablage schreiben … */
    const tag = (value) => (value == null ? null : token + ':' + value)
    /** … und nur annehmen, wenn sie aus diesem Dokument stammt */
    const untag = (value) => {
        if (typeof value !== 'string' || !value.startsWith(token + ':')) return null
        const n = Number(value.slice(token.length + 1))
        return Number.isInteger(n) ? n : null
    }
    const srcAttribute = {
        default: null,
        parseHTML: (el) => untag(el.getAttribute('data-src')),
        renderHTML: (attrs) => (attrs.src == null ? {} : { 'data-src': tag(attrs.src) }),
    }

    const Document = Node.create({ name: 'doc', topNode: true, content: 'block+' })

    const Paragraph = Node.create({
        name: 'paragraph',
        priority: 1000,
        group: 'block',
        content: 'inline*',
        addAttributes() {
            return {
                src: srcAttribute,
                align: {
                    default: 'left',
                    parseHTML: (el) => (ALIGNMENTS.includes(el.style.textAlign) ? el.style.textAlign : 'left'),
                    renderHTML: () => ({}),
                },
                level: {
                    default: 0,
                    parseHTML: (el) => {
                        const heading = /^H([1-6])$/.exec(el.tagName)
                        return heading ? Number(heading[1]) : Number(el.getAttribute('data-level')) || 0
                    },
                    renderHTML: (attrs) => (attrs.level ? { 'data-level': attrs.level } : {}),
                },
                // Nur Anzeige: Listenzugehörigkeit und Absatzabstände aus der Datei
                list: { default: null, rendered: false },
                css: { default: null, rendered: false },
            }
        },
        parseHTML() {
            return [{ tag: 'p' }, { tag: 'h1' }, { tag: 'h2' }, { tag: 'h3' }, { tag: 'h4' }, { tag: 'h5' }, { tag: 'h6' }]
        },
        renderHTML({ node, HTMLAttributes }) {
            const style = [node.attrs.css, node.attrs.align !== 'left' ? 'text-align:' + node.attrs.align : ''].filter(Boolean).join(';')
            return ['p', mergeAttributes(HTMLAttributes, {
                class: 'oserp-doc-p' + (node.attrs.level ? ' oserp-doc-h oserp-doc-h' + node.attrs.level : ''),
                style: style || null,
            }), 0]
        },
        addCommands() {
            return {
                setParagraphLevel: (level) => ({ commands }) => commands.updateAttributes('paragraph', { level }),
                setParagraphAlign: (align) => ({ commands }) => commands.updateAttributes('paragraph', { align }),
            }
        },
        addKeyboardShortcuts() {
            return {
                // Zeilenschaltung am Ende einer Überschrift: weiter mit normalem Absatz
                Enter: () => {
                    const { $from, empty } = this.editor.state.selection
                    const node = $from.parent
                    if (!empty || node.type.name !== 'paragraph' || !node.attrs.level) return false
                    if ($from.parentOffset !== node.content.size) return false
                    return this.editor.chain().splitBlock().updateAttributes('paragraph', { level: 0 }).run()
                },
            }
        },
    })

    const Run = Mark.create({
        name: 'run',
        inclusive: true,
        addAttributes() {
            return {
                rid: {
                    default: null,
                    parseHTML: (el) => untag(el.getAttribute('data-rid')),
                    renderHTML: (attrs) => (attrs.rid == null ? {} : { 'data-rid': tag(attrs.rid) }),
                },
                css: {
                    default: null,
                    parseHTML: (el) => el.getAttribute('data-css') || null,
                    renderHTML: (attrs) => (attrs.css ? { style: attrs.css, 'data-css': attrs.css } : {}),
                },
            }
        },
        parseHTML() {
            // Nur Textstücke aus diesem Dokument behalten ihr Zeichenformat
            return [{ tag: 'span[data-rid]', getAttrs: (el) => (untag(el.getAttribute('data-rid')) == null ? false : null) }]
        },
        renderHTML({ HTMLAttributes }) {
            return ['span', HTMLAttributes, 0]
        },
    })

    const Link = Mark.create({
        name: 'link',
        inclusive: false,
        addAttributes() {
            return {
                hid: {
                    default: null,
                    parseHTML: (el) => untag(el.getAttribute('data-hid')),
                    renderHTML: (attrs) => (attrs.hid == null ? {} : { 'data-hid': tag(attrs.hid) }),
                },
                href: {
                    default: '',
                    parseHTML: (el) => el.getAttribute('title') || '',
                    renderHTML: (attrs) => (attrs.href ? { title: attrs.href } : {}),
                },
            }
        },
        parseHTML() {
            return [{ tag: 'span[data-hid]', getAttrs: (el) => (untag(el.getAttribute('data-hid')) == null ? false : null) }]
        },
        renderHTML({ HTMLAttributes }) {
            // Kein <a>: im Editor soll ein Klick den Cursor setzen, nicht die Seite verlassen
            return ['span', mergeAttributes(HTMLAttributes, { class: 'oserp-doc-link' }), 0]
        },
    })

    const Atom = Node.create({
        name: 'atom',
        group: 'inline',
        inline: true,
        atom: true,
        selectable: true,
        draggable: true,
        addAttributes() {
            return {
                aid: {
                    default: null,
                    parseHTML: (el) => untag(el.getAttribute('data-aid')),
                    renderHTML: (attrs) => ({ 'data-aid': tag(attrs.aid) }),
                },
                kind: {
                    default: 'object',
                    parseHTML: (el) => el.getAttribute('data-kind') || 'object',
                    renderHTML: (attrs) => ({ 'data-kind': attrs.kind }),
                },
                label: {
                    default: '',
                    parseHTML: (el) => el.getAttribute('data-label') || '',
                    renderHTML: (attrs) => ({ 'data-label': attrs.label || '' }),
                },
                w: { default: null, parseHTML: (el) => Number(el.getAttribute('data-w')) || null, renderHTML: (attrs) => (attrs.w ? { 'data-w': attrs.w } : {}) },
                h: { default: null, parseHTML: (el) => Number(el.getAttribute('data-h')) || null, renderHTML: (attrs) => (attrs.h ? { 'data-h': attrs.h } : {}) },
            }
        },
        parseHTML() {
            return [{ tag: 'span[data-aid]', getAttrs: (el) => (untag(el.getAttribute('data-aid')) == null ? false : null) }]
        },
        renderHTML({ node, HTMLAttributes }) {
            return ['span', mergeAttributes(HTMLAttributes, {
                class: 'oserp-doc-atom oserp-doc-atom--' + node.attrs.kind,
                contenteditable: 'false',
            }), node.attrs.label || '']
        },
        addNodeView() {
            // Bilder zeigen ihr Bild, alles andere bleibt ein beschriftetes Kästchen
            return ({ node, HTMLAttributes }) => {
                const url = node.attrs.kind === 'image' ? imageUrl(node.attrs.aid) : null
                const dom = document.createElement('span')
                for (const [name, value] of Object.entries(HTMLAttributes)) {
                    if (value != null) dom.setAttribute(name, value)
                }
                dom.className = 'oserp-doc-atom oserp-doc-atom--' + node.attrs.kind
                dom.contentEditable = 'false'
                if (url) {
                    const img = document.createElement('img')
                    img.src = url
                    img.alt = node.attrs.label || ''
                    img.draggable = false
                    if (node.attrs.w) img.style.width = node.attrs.w + 'px'
                    dom.classList.add('oserp-doc-atom--shown')
                    dom.appendChild(img)
                } else {
                    dom.textContent = atomLabel(node.attrs.kind, node.attrs.label)
                }
                return { dom }
            }
        },
    })

    const Locked = Node.create({
        name: 'locked',
        group: 'block',
        atom: true,
        selectable: true,
        draggable: false,
        addAttributes() {
            return {
                src: srcAttribute,
                kind: {
                    default: 'object',
                    parseHTML: (el) => el.getAttribute('data-kind') || 'object',
                    renderHTML: (attrs) => ({ 'data-kind': attrs.kind }),
                },
                text: {
                    default: '',
                    parseHTML: (el) => el.getAttribute('data-text') || '',
                    renderHTML: (attrs) => ({ 'data-text': attrs.text || '' }),
                },
            }
        },
        parseHTML() {
            // Geschützte Abschnitte lassen sich nur innerhalb desselben Dokuments verschieben
            return [{ tag: 'div[data-locked]', getAttrs: (el) => (untag(el.getAttribute('data-src')) == null ? false : null) }]
        },
        renderHTML({ node, HTMLAttributes }) {
            return ['div', mergeAttributes(HTMLAttributes, { class: 'oserp-doc-locked', 'data-locked': '', contenteditable: 'false' }),
                ['span', { class: 'oserp-doc-locked__label' }, lockedLabel(node.attrs.kind)],
                ['span', { class: 'oserp-doc-locked__text' }, node.attrs.text || ''],
            ]
        },
    })

    /**
     * Textrahmen: sein Inhalt ist bearbeitbar wie der übrige Text. In der Datei
     * hängt der Rahmen an seinem Ankerabsatz (dort als kleines Stück sichtbar);
     * hier steht er als eigener Block gleich dahinter.
     */
    const Box = Node.create({
        name: 'box',
        group: 'block',
        content: 'block+',
        isolating: true,
        defining: true,
        addAttributes() {
            return { src: srcAttribute }
        },
        parseHTML() {
            // Ein Rahmen aus einem anderen Dokument wird zu gewöhnlichem Text (sein Inhalt bleibt)
            return [{ tag: 'div[data-box]', getAttrs: (el) => (untag(el.getAttribute('data-src')) == null ? false : null) }]
        },
        renderHTML({ HTMLAttributes }) {
            return ['div', mergeAttributes(HTMLAttributes, { class: 'oserp-doc-box', 'data-box': '' }), 0]
        },
    })

    const DocTable = Table.extend({
        addAttributes() {
            return {
                ...this.parent?.(),
                src: srcAttribute,
                // Tabellen mit verbundenen Zellen: Zeilen und Spalten lassen sich nicht einfügen oder löschen
                fixed: {
                    default: false,
                    parseHTML: (el) => el.hasAttribute('data-fixed'),
                    renderHTML: (attrs) => (attrs.fixed ? { 'data-fixed': '' } : {}),
                },
            }
        },
    }).configure({ resizable: false, HTMLAttributes: { class: 'oserp-doc-table' } })

    const DocTableRow = TableRow.extend({
        content: 'tableCell*',
        addAttributes() {
            return { ...this.parent?.(), src: srcAttribute }
        },
    })

    const DocTableCell = TableCell.extend({
        content: 'block+',
        addAttributes() {
            return {
                ...this.parent?.(),
                // Herkunft der Zelle: daran erkennt das Speichern eingefügte und gelöschte Spalten
                src: srcAttribute,
                css: { default: null, rendered: false },
            }
        },
        renderHTML({ node, HTMLAttributes }) {
            return ['td', mergeAttributes(this.options.HTMLAttributes, HTMLAttributes, { style: node.attrs.css || null }), 0]
        },
    })

    /** Aufzählungszeichen und Nummern: bei jeder Änderung neu durchgezählt */
    const ListMarkers = Extension.create({
        name: 'listMarkers',
        addProseMirrorPlugins() {
            const decorate = (doc) => {
                const positions = []
                const markers = listMarkers((callback) => {
                    doc.descendants((node, pos) => {
                        if (node.type.name === 'paragraph' && node.attrs.list) {
                            positions.push([pos, node])
                            callback(node.attrs.list, pos)
                        }
                        return node.type.name !== 'paragraph'
                    })
                })
                return DecorationSet.create(doc, positions.map(([pos, node]) => Decoration.node(pos, pos + node.nodeSize, {
                    class: 'oserp-doc-li',
                    'data-marker': markers.get(pos) ?? '',
                    style: '--oserp-doc-depth:' + (node.attrs.list.depth || 0),
                })))
            }
            return [new Plugin({
                key: new PluginKey('oserpListMarkers'),
                state: {
                    init: (config, state) => decorate(state.doc),
                    apply: (tr, old) => (tr.docChanged ? decorate(tr.doc) : old),
                },
                props: {
                    decorations(state) { return this.getState(state) },
                },
            })]
        },
    })

    return [
        Document,
        Paragraph,
        StarterKit.configure({
            document: false,
            paragraph: false,
            heading: false,
            blockquote: false,
            bulletList: false,
            orderedList: false,
            listItem: false,
            listKeymap: false,
            code: false,
            codeBlock: false,
            horizontalRule: false,
            link: false,
            // Kein automatisch angehängter Absatz: er wäre eine Änderung am Dokument
            trailingNode: false,
        }),
        Run,
        Link,
        Atom,
        Locked,
        Box,
        DocTable,
        DocTableRow,
        DocTableCell,
        ListMarkers,
    ]
}

/** Schema ohne Editor (für Tests und zum Prüfen gelesener Dokumente) */
export function createTextSchema(options) {
    return getSchema(createTextExtensions(options))
}
