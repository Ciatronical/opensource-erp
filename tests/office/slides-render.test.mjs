// tests/office/slides-render.test.mjs
//
// HTML-Darstellung der Folien und der Rückweg aus dem bearbeiteten HTML.
// Das HTML wird mit xmldom gelesen (nur wohlgeformtes XHTML nötig).

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { DOMParser } from '@xmldom/xmldom'
import { loadSlidesDocument } from '../../src/core/lib/office/slides-load.js'
import { textHtml, extractParagraphs, shapeStyle, locateInParagraph, paragraphBlocks, esc } from '../../src/core/lib/office/slides-render.js'
import { FIXTURES, load } from './helpers.mjs'

const dom = (html) => new DOMParser().parseFromString(`<root>${html.replace(/<br>/g, '<br/>')}</root>`, 'text/xml').documentElement

for (const ext of ['pptx', 'odp']) {
    test(`${ext}: Text → HTML → Absätze ergibt den Ausgangstext`, () => {
        const doc = loadSlidesDocument(load(`${FIXTURES}/eigene/praesentation-formatiert.${ext}`), ext)
        for (const slide of doc.slides) {
            for (const shape of slide.shapes) {
                if (shape.kind !== 'text') continue
                const root = dom(textHtml(shape))
                const items = extractParagraphs(root)
                assert.deepEqual(items.map((i) => i.text), shape.paragraphs.map((p) => p.text))
                assert.deepEqual(items.map((i) => i.src), shape.paragraphs.map((_, i) => i))
            }
        }
    })
}

test('Auslesen: Enter erzeugt doppelte Nummern, Löschen lässt Nummern aus, Platzhalter-Umbruch zählt nicht', () => {
    assert.deepEqual(extractParagraphs(dom('<div data-p="0">Ab</div><div data-p="0">cd</div><div data-p="2"><br></div>')),
        [{ src: 0, text: 'Ab' }, { src: null, text: 'cd' }, { src: 2, text: '' }])
    assert.deepEqual(extractParagraphs(dom('<div data-p="1">Eins<br><br></div>')), [{ src: 1, text: 'Eins\v' }])
    assert.deepEqual(extractParagraphs(dom('<div data-p="0">a<br>b</div>')), [{ src: 0, text: 'a\vb' }])
    // loser Text im Wurzelelement (alles gelöscht und neu getippt)
    assert.deepEqual(extractParagraphs(dom('Neu')), [{ src: null, text: 'Neu' }])
    // verschachtelte Blöcke, Leerzeichen-Sonderzeichen
    assert.deepEqual(extractParagraphs(dom('<div><div data-p="0">a&#160;b&#8203;c</div><div data-p="1"><span>x</span><b>y</b></div></div>')),
        [{ src: 0, text: 'a bc' }, { src: 1, text: 'xy' }])
    // Felder zählen als ein Zeichen
    assert.deepEqual(extractParagraphs(dom('<div data-p="0">Seite <span data-field="1">3</span></div>')), [{ src: 0, text: 'Seite ￼' }])
})

test('Auswahl nach dem Neuzeichnen: Versatz im Absatz → Stelle im DOM', () => {
    const root = dom('<div data-p="0"><span>Hallo </span><span>Welt</span><br/>Zeile</div>')
    const [block] = paragraphBlocks(root)
    const at = (n) => locateInParagraph(block, n)
    assert.equal(at(0).node.data, 'Hallo ')
    assert.deepEqual([at(3).node.data, at(3).offset], ['Hallo ', 3])
    assert.deepEqual([at(8).node.data, at(8).offset], ['Welt', 2])
    // Zeile 2 beginnt nach dem Umbruch: Versatz 11
    assert.deepEqual([at(11).node.data, at(11).offset], ['Zeile', 0])
    assert.deepEqual([at(13).node.data, at(13).offset], ['Zeile', 2])
})

test('Stil: Lage, Drehung, Füllung, Rand und Maskierung', () => {
    const css = shapeStyle({ kind: 'text', x: 10, y: 20, w: 100, h: 50, rot: 15, fill: '#ff0000', stroke: { width: 2, color: '#000', dash: 'solid' }, geom: 'ellipse' })
    assert.match(css, /left:10px;top:20px;width:100px;height:50px/)
    assert.match(css, /rotate\(15deg\)/)
    assert.match(css, /background:#ff0000/)
    assert.match(css, /border-radius:50%/)
    assert.equal(esc('<a href="x">&</a>'), '&lt;a href=&quot;x&quot;&gt;&amp;&lt;/a&gt;')
    // Text mit Sonderzeichen landet maskiert im HTML
    const html = textHtml({ paragraphs: [{ size: 18, align: 'l', marL: 0, indent: 0, runs: [{ type: 'text', text: '<b>&', len: 4 }], text: '<b>&' }] })
    assert.ok(html.includes('&lt;b&gt;&amp;') && !html.includes('<b>'))
})
