// tests/office/text.test.mjs
//
// Texteditor (DOCX, ODT): Format-Treue an echten Dateien aus Microsoft Word und
// LibreOffice. Der Editor selbst (Tiptap) braucht einen Browser; die Tests
// arbeiten darum mit seinem Schema und dem Dokument als JSON — genau dem, was
// der Editor beim Speichern übergibt — und lassen das Ergebnis von einem
// echten LibreOffice gegenlesen.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { loadDocx } from '../../src/core/lib/office/text-docx.js'
import { loadOdt } from '../../src/core/lib/office/text-odt.js'
import { createTextSchema } from '../../src/core/lib/office/text-schema.js'
import { openPackage } from '../../src/core/lib/office/package.js'
import { NS, descendants, nodeXml, kid } from '../../src/core/lib/office/xml.js'
import { fixtures, fixture, load, compareParts, hasLibreOffice, libreOfficeText } from './helpers.mjs'

const schema = createTextSchema({ token: 'test' })
const LOADERS = { docx: loadDocx, odt: loadOdt }
const MAIN_PART = { docx: 'word/document.xml', odt: 'content.xml' }
const MARKER = 'GEÄNDERT-äöüß-42'

/** Dokument so, wie der Editor es zurückgibt: einmal durch das Schema */
function throughSchema(content) {
    const node = schema.nodeFromJSON(content)
    node.check()
    return node.toJSON()
}

const clone = (value) => JSON.parse(JSON.stringify(value))

/** XML aller Absätze des Hauptteils, in Dokumentreihenfolge */
function paragraphXml(bytes, ext) {
    const doc = openPackage(bytes).readXml(MAIN_PART[ext])
    const list = ext === 'docx'
        ? descendants(doc.documentElement, NS.w, 'p')
        : [...descendants(doc.documentElement, NS.text, 'p'), ...descendants(doc.documentElement, NS.text, 'h')]
    return list.map(nodeXml)
}

/** Erster Absatz der obersten Ebene mit Text: [Index, Knoten] */
function firstTextParagraph(content, from = 0) {
    for (let i = from; i < content.content.length; i++) {
        const node = content.content[i]
        if (node.type === 'paragraph' && (node.content || []).some((item) => item.type === 'text' && item.text.trim().length > 2)) return [i, node]
    }
    return [-1, null]
}

const plainText = (node) => (node.content || []).map((item) => (item.type === 'text' ? item.text : '')).join('')

/** Text, wie LibreOffice ihn liest, auf das Wesentliche gebracht */
const normalize = (text) => text.replace(/﻿/g, '').replace(/[ \t]+/g, ' ').replace(/\s*\n\s*/g, '\n').trim()

for (const ext of ['docx', 'odt']) {
    const open = LOADERS[ext]

    for (const file of fixtures(ext)) {
        const label = `${file.source}/${file.name}`

        test(`Text unverändert speichern: ${label}`, () => {
            const bytes = load(file.path)
            const doc = open(bytes)
            const diff = compareParts(bytes, doc.save(throughSchema(doc.content)))
            assert.deepEqual([diff.equivalent, diff.different, diff.added, diff.removed], [[], [], [], []])
        })

        test(`Text: einen Absatz ändern: ${label}`, (t) => {
            const bytes = load(file.path)
            const doc = open(bytes)
            const content = throughSchema(doc.content)
            const [index, paragraph] = firstTextParagraph(content)
            if (index < 0) return t.skip('kein bearbeitbarer Absatz mit Text')
            const textNode = [...paragraph.content].reverse().find((item) => item.type === 'text')
            const marksBefore = clone(textNode.marks || [])
            textNode.text += ' ' + MARKER

            const saved = doc.save(content)
            const diff = compareParts(bytes, saved)
            assert.deepEqual(diff.different, [MAIN_PART[ext]], 'nur der Hauptteil ändert sich')
            assert.deepEqual([diff.equivalent, diff.added, diff.removed], [[], [], []])

            const before = paragraphXml(bytes, ext)
            const after = paragraphXml(saved, ext)
            assert.equal(after.length, before.length, 'Zahl der Absätze')
            const changed = before.filter((xml, i) => xml !== after[i]).length
            assert.equal(changed, 1, 'genau ein Absatz ist anders')

            // Neu geöffnet: Text da, Zeichenformat des geänderten Stücks erhalten
            const again = throughSchema(open(saved).content)
            const reread = again.content[index]
            assert.ok(plainText(reread).endsWith(MARKER))
            const rereadText = [...reread.content].reverse().find((item) => item.type === 'text')
            const style = (marks) => marks.map((mark) => mark.type + (mark.attrs?.css || '')).sort()
            assert.deepEqual(style(rereadText.marks || []), style(marksBefore))
            assert.equal(again.content.length, content.content.length, 'Zahl der Blöcke')

            // Erneutes Speichern des neu geöffneten Stands ändert nichts mehr
            const second = compareParts(saved, open(saved).save(again))
            assert.deepEqual([second.equivalent, second.different], [[], []])
        })

        test(`Text: LibreOffice liest das Geänderte: ${label}`, (t) => {
            if (!hasLibreOffice()) return t.skip('kein LibreOffice')
            const bytes = load(file.path)
            const doc = open(bytes)
            const content = throughSchema(doc.content)
            const [index, paragraph] = firstTextParagraph(content)
            if (index < 0) return t.skip('kein bearbeitbarer Absatz mit Text')
            const textNode = [...paragraph.content].reverse().find((item) => item.type === 'text')
            textNode.text += ' ' + MARKER

            const original = normalize(libreOfficeText(bytes, ext))
            const changed = normalize(libreOfficeText(doc.save(content), ext))
            assert.ok(changed.includes(MARKER), 'geänderter Text kommt an')
            assert.equal(changed.replace(' ' + MARKER, '').replace(MARKER, ''), original, 'der übrige Text ist unverändert')
        })
    }
}

// ─────────────────────── Einzelne Bearbeitungen ───────────────────────

/** Bearbeiten, speichern, neu öffnen: liefert { saved, again, doc } */
function edit(relPath, change) {
    const ext = relPath.split('.').pop()
    const bytes = fixture(relPath)
    const doc = LOADERS[ext](bytes)
    const content = throughSchema(doc.content)
    change(content, doc)
    const saved = doc.save(throughSchema(content))
    return { bytes, saved, ext, again: throughSchema(LOADERS[ext](saved).content) }
}

/** LibreOffice öffnet die Datei und liefert ihren Text (oder null ohne LibreOffice) */
function officeText(saved, ext) {
    return hasLibreOffice() ? normalize(libreOfficeText(saved, ext)) : null
}

for (const relPath of ['poi/SampleDoc.docx', 'libreoffice/SampleDoc.odt']) {
    test(`Absatz teilen, neuer Absatz, löschen, verschieben: ${relPath}`, () => {
        // Teilen: zweiter Absatz mit derselben Herkunft (so entsteht er im Editor bei Enter)
        let result = edit(relPath, (content) => {
            const [index, paragraph] = firstTextParagraph(content)
            const half = clone(paragraph)
            half.content = [{ ...clone(paragraph.content.find((item) => item.type === 'text')), text: 'Zweite Hälfte ' + MARKER }]
            content.content.splice(index + 1, 0, half)
            // Getippter Absatz ohne jede Herkunft
            content.content.splice(index + 2, 0, { type: 'paragraph', content: [{ type: 'text', text: 'Ganz neu ' + MARKER }] })
        })
        const before = throughSchema(LOADERS[result.ext](result.bytes).content).content.length
        assert.equal(result.again.content.length, before + 2)
        let text = officeText(result.saved, result.ext)
        if (text) {
            assert.ok(text.includes('Zweite Hälfte ' + MARKER))
            assert.ok(text.includes('Ganz neu ' + MARKER))
        }

        // Löschen
        let removed = ''
        result = edit(relPath, (content) => {
            const [index, paragraph] = firstTextParagraph(content)
            removed = plainText(paragraph).trim()
            content.content.splice(index, 1)
        })
        assert.equal(result.again.content.length, before - 1)
        assert.ok(!result.again.content.some((node) => plainText(node).trim() === removed))
        text = officeText(result.saved, result.ext)
        if (text) assert.ok(!text.split('\n').includes(removed))

        // Verschieben: die ersten beiden Textabsätze tauschen
        let order = []
        result = edit(relPath, (content) => {
            const [a] = firstTextParagraph(content)
            const [b] = firstTextParagraph(content, a + 1)
            order = [plainText(content.content[b]), plainText(content.content[a])]
            const [moved] = content.content.splice(b, 1)
            content.content.splice(a, 0, moved)
        })
        const texts = result.again.content.map(plainText)
        assert.ok(texts.indexOf(order[0]) < texts.indexOf(order[1]), 'Reihenfolge getauscht')
        assert.equal(result.again.content.length, before)
        // Verschobene Absätze sind dieselben wie vorher, nicht neu geschrieben
        const xmlBefore = paragraphXml(result.bytes, result.ext).sort()
        const xmlAfter = paragraphXml(result.saved, result.ext).sort()
        assert.deepEqual(xmlAfter, xmlBefore)
    })

    test(`Fett, Ausrichtung: ${relPath}`, () => {
        let index = -1
        const result = edit(relPath, (content) => {
            let paragraph
            [index, paragraph] = firstTextParagraph(content)
            const textNode = paragraph.content.find((item) => item.type === 'text')
            const wasBold = (textNode.marks || []).some((mark) => mark.type === 'bold')
            textNode.marks = (textNode.marks || []).filter((mark) => mark.type !== 'bold')
            if (!wasBold) textNode.marks.push({ type: 'bold' })
            paragraph.attrs.align = paragraph.attrs.align === 'center' ? 'right' : 'center'
        })
        const original = throughSchema(LOADERS[result.ext](result.bytes).content).content[index]
        const reread = result.again.content[index]
        const isBold = (node) => (node.content.find((item) => item.type === 'text').marks || []).some((mark) => mark.type === 'bold')
        assert.equal(isBold(reread), !isBold(original), 'fett umgeschaltet')
        assert.notEqual(reread.attrs.align, original.attrs.align)
        assert.equal(plainText(reread), plainText(original), 'Text unverändert')
        const text = officeText(result.saved, result.ext)
        if (text) assert.equal(text, officeText(result.bytes, result.ext))
    })
}

for (const relPath of ['poi/HeaderFooterUnicode.docx', 'libreoffice/HeaderFooterUnicode.odt', 'poi/60316.docx']) {
    test(`Überschriftsebene setzen und zurücknehmen: ${relPath}`, () => {
        const ext = relPath.split('.').pop()
        const levels = LOADERS[ext](fixture(relPath)).headingLevels
        assert.ok(levels.includes(1), 'Dokument kennt Überschrift 1')
        let index = -1
        let was = 0
        const result = edit(relPath, (content) => {
            index = content.content.findIndex((node) => node.type === 'paragraph' && plainText(node).trim())
            was = content.content[index].attrs.level
            content.content[index].attrs.level = was === 1 ? 0 : 1
        })
        assert.equal(result.again.content[index].attrs.level, was === 1 ? 0 : 1)
    })
}

for (const relPath of ['poi/TestTableColumns.docx', 'libreoffice/SampleDoc.odt', 'poi/IllustrativeCases.docx', 'libreoffice/IllustrativeCases.odt']) {
    test(`Tabelle: Zelle ändern, Zeile anfügen, neue Tabelle: ${relPath}`, () => {
        let rowsBefore = 0
        let hadTable = false
        const result = edit(relPath, (content) => {
            const table = content.content.find((node) => node.type === 'table' && !node.attrs.fixed)
            if (table) {
                hadTable = true
                rowsBefore = table.content.length
                // Text in der ersten Zelle ändern
                const first = table.content[0].content[0].content.find((node) => node.type === 'paragraph')
                first.content = [...(first.content || []), { type: 'text', text: 'Zelle ' + MARKER }]
                // Neue Zeile, wie der Editor sie anlegt: ohne Herkunft, leere Absätze
                const row = { type: 'tableRow', content: table.content[0].content.map((cell, i) => ({
                    type: 'tableCell',
                    attrs: { colspan: cell.attrs.colspan },
                    content: [{ type: 'paragraph', content: [{ type: 'text', text: `Neu${i} ${MARKER}` }] }],
                })) }
                table.content.push(row)
            }
            // Ganz neue Tabelle mit 2 × 3 Zellen ans Ende
            content.content.push({ type: 'table', content: [0, 1].map((r) => ({
                type: 'tableRow',
                content: [0, 1, 2].map((c) => ({ type: 'tableCell', content: [{ type: 'paragraph', content: [{ type: 'text', text: `T${r}${c}-${MARKER}` }] }] })),
            })) })
        })
        const tables = result.again.content.filter((node) => node.type === 'table')
        if (hadTable) {
            const table = tables.find((node) => !node.attrs.fixed && node.content.length === rowsBefore + 1)
            assert.ok(table, 'Tabelle hat eine Zeile mehr')
            assert.ok(plainText(table.content[0].content[0].content[0]).includes('Zelle ' + MARKER))
            assert.equal(plainText(table.content[rowsBefore].content[0].content[0]), `Neu0 ${MARKER}`)
        }
        const fresh = tables[tables.length - 1]
        assert.equal(fresh.content.length, 2)
        assert.equal(fresh.content[1].content.length, 3)
        assert.equal(plainText(fresh.content[1].content[2].content[0]), `T12-${MARKER}`)
        const text = officeText(result.saved, result.ext)
        if (text) {
            assert.ok(text.includes(`T12-${MARKER}`))
            if (hadTable) assert.ok(text.includes(`Neu0 ${MARKER}`) && text.includes('Zelle ' + MARKER))
        }
    })
}

for (const relPath of ['poi/Numbering.docx', 'libreoffice/Numbering.odt', 'poi/ComplexNumberedLists.docx']) {
    test(`Liste: neuer Punkt hinter einem vorhandenen: ${relPath}`, () => {
        let listed = 0
        const result = edit(relPath, (content) => {
            const index = content.content.findIndex((node) => node.type === 'paragraph' && node.attrs.list && node.attrs.list.kind !== 'none' && plainText(node).trim())
            assert.ok(index >= 0, 'Dokument hat einen Listenpunkt')
            listed = content.content.filter((node) => node.attrs?.list && node.attrs.list.kind !== 'none').length
            const item = clone(content.content[index])
            item.content = [{ ...clone(item.content.find((part) => part.type === 'text')), text: 'Neuer Punkt ' + MARKER }]
            content.content.splice(index + 1, 0, item)
        })
        const after = result.again.content.filter((node) => node.attrs?.list && node.attrs.list.kind !== 'none')
        assert.equal(after.length, listed + 1, 'ein Listenpunkt mehr')
        assert.ok(after.some((node) => plainText(node) === 'Neuer Punkt ' + MARKER))
        const text = officeText(result.saved, result.ext)
        if (text) assert.ok(text.includes('Neuer Punkt ' + MARKER))
    })
}

// ─────────────────────────── Seitenlayout ───────────────────────────

test('Seitenlayout: Format und Ränder werden gelesen', () => {
    const a4 = loadDocx(fixture('poi/SampleDoc.docx')).page
    assert.deepEqual([a4.width, a4.height], [210, 297])
    const letter = loadDocx(fixture('poi/HeaderFooterUnicode.docx')).page
    assert.deepEqual([letter.width, letter.height], [215.9, 279.4])
    assert.ok(letter.marginLeft > 10 && letter.marginLeft < 40)
    const odt = loadOdt(fixture('libreoffice/HeaderFooterUnicode.odt')).page
    assert.deepEqual([odt.width, odt.height], [215.9, 279.4])
    // LibreOffice hat die Ränder aus der Word-Datei übernommen: beide Leser müssen dasselbe sehen
    assert.ok(Math.abs(odt.marginLeft - letter.marginLeft) < 0.2)
    assert.ok(Math.abs(odt.marginRight - letter.marginRight) < 0.2)
})

test('Seitenlayout: bleibt beim Bearbeiten unangetastet (Abschnitt, Kopf- und Fußzeilen)', () => {
    for (const relPath of ['poi/PageSpecificHeadFoot.docx', 'poi/HeaderFooterUnicode.docx', 'libreoffice/HeaderFooterUnicode.odt']) {
        const { bytes, saved, ext } = edit(relPath, (content) => {
            const [, paragraph] = firstTextParagraph(content)
            paragraph.content.push({ type: 'text', text: MARKER })
        })
        const diff = compareParts(bytes, saved)
        assert.deepEqual(diff.different, [MAIN_PART[ext]], relPath)
        if (ext === 'docx') {
            const section = (data) => descendants(openPackage(data).readXml(MAIN_PART.docx).documentElement, NS.w, 'sectPr').map(nodeXml)
            assert.deepEqual(section(saved), section(bytes), 'Abschnittsangaben mit Seitenformat')
            assert.ok(diff.identical.some((name) => /header\d*\.xml$/.test(name)), 'Kopfzeile byte-identisch')
        } else {
            assert.ok(diff.identical.includes('styles.xml'), 'styles.xml mit Seitenformat byte-identisch')
        }
    }
})

// ────────────────── Warnungen bei nicht unterstützten Inhalten ──────────────────

test('Warnungen: Änderungsverfolgung, Fußnoten, Kopfzeilen, Steuerelemente, Objekte', () => {
    const codes = (doc) => Object.fromEntries(doc.warnings.map((warning) => [warning.code, warning.count]))
    assert.equal(codes(loadDocx(fixture('poi/delins.docx'))).tracked_changes, 15)
    assert.ok(codes(loadDocx(fixture('poi/Tika-792.docx'))).tracked_changes > 0)
    assert.equal(codes(loadDocx(fixture('poi/footnotes.docx'))).notes, 1)
    assert.equal(codes(loadOdt(fixture('libreoffice/footnotes.odt'))).notes, 1)
    assert.equal(codes(loadDocx(fixture('poi/HeaderFooterUnicode.docx'))).header_footer, 1)
    assert.equal(codes(loadOdt(fixture('libreoffice/HeaderFooterUnicode.odt'))).header_footer, 1)
    assert.ok(codes(loadDocx(fixture('poi/60316.docx'))).locked > 0)
    assert.ok(codes(loadDocx(fixture('poi/VariousPictures.docx'))).objects > 0)
    assert.equal(codes(loadDocx(fixture('poi/SampleDoc.docx'))).tracked_changes, undefined)
})

test('Geschützte Abschnitte bleiben beim Bearbeiten Byte für Byte erhalten', () => {
    for (const relPath of ['poi/delins.docx', 'poi/60316.docx', 'poi/Bug54849.docx']) {
        const lockedXml = (data) => {
            const body = kid(openPackage(data).readXml(MAIN_PART.docx).documentElement, NS.w, 'body')
            const out = []
            for (let node = body.firstChild; node; node = node.nextSibling) {
                if (node.nodeType === 1 && (node.localName === 'sdt' || descendants(node, NS.w, 'ins').length || descendants(node, NS.w, 'del').length)) out.push(nodeXml(node))
            }
            return out
        }
        const { bytes, saved, again } = edit(relPath, (content) => {
            const [, paragraph] = firstTextParagraph(content)
            paragraph.content.push({ type: 'text', text: MARKER })
        })
        assert.ok(again.content.some((node) => node.type === 'locked'), relPath)
        assert.deepEqual(lockedXml(saved), lockedXml(bytes), relPath)
    }
})

test('Bilder: werden zum Anzeigen geliefert und bleiben beim Bearbeiten erhalten', () => {
    for (const relPath of ['poi/VariousPictures.docx', 'libreoffice/VariousPictures.odt']) {
        const ext = relPath.split('.').pop()
        const doc = LOADERS[ext](fixture(relPath))
        assert.ok(doc.images.size >= 1, relPath + ': anzeigbare Bilder')
        for (const image of doc.images.values()) assert.ok(image.bytes.length > 100 && /^image\//.test(image.mime))
        // Text in einem Absatz mit Bild ändern: das Bild bleibt im Absatz
        const { bytes, saved, again } = edit(relPath, (content) => {
            const paragraph = content.content.find((node) => (node.content || []).some((item) => item.type === 'atom' && item.attrs.kind === 'image'))
            paragraph.content.push({ type: 'text', text: MARKER })
        })
        const images = (content) => content.content.flatMap((node) => (node.content || []).filter((item) => item.type === 'atom' && item.attrs.kind === 'image')).length
        assert.equal(images(again), images(throughSchema(doc.content)), relPath)
        const diff = compareParts(bytes, saved)
        assert.ok(diff.identical.some((name) => /\.(png|jpe?g|gif)$/i.test(name)), 'Bilddateien byte-identisch')
        assert.deepEqual(diff.different, [MAIN_PART[ext]])
    }
})
