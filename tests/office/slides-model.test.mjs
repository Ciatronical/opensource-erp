// tests/office/slides-model.test.mjs
//
// Das Anzeigemodell: Warnungen, geerbte Lage von Platzhaltern, Bilder, Gruppen,
// Tabellen — und dass nicht verstandene Inhalte beim Speichern unberührt bleiben.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { loadSlidesDocument } from '../../src/core/lib/office/slides-load.js'
import { FIXTURES, fixture, load, compareParts } from './helpers.mjs'
import { NS, parseXml } from '../../src/core/lib/office/xml.js'
import { openPackage } from '../../src/core/lib/office/package.js'
import { allFiles, extOf, open, packageProblems, pickParagraph } from './slides-helpers.mjs'

const codes = (doc) => Object.fromEntries(doc.warnings.map((w) => [w.code, w.count ?? true]))
const own = (name) => load(`${FIXTURES}/eigene/${name}`)

test('Warnungen: Diagramme, SmartArt, Notizen', () => {
    assert.equal(codes(loadSlidesDocument(fixture('poi/bar-chart.pptx'), 'pptx')).charts, 1)
    assert.equal(codes(loadSlidesDocument(fixture('libreoffice/bar-chart.odp'), 'odp')).charts, 1)
    assert.equal(codes(loadSlidesDocument(fixture('poi/SmartArt.pptx'), 'pptx')).smartart, 1)
    assert.equal(codes(loadSlidesDocument(fixture('poi/SampleShow.pptx'), 'pptx')).notes, 2)
    assert.equal(codes(loadSlidesDocument(fixture('libreoffice/SampleShow.odp'), 'odp')).notes, 2)
    assert.deepEqual(codes(loadSlidesDocument(fixture('poi/60042.pptx'), 'pptx')), {})
    for (const ext of ['pptx', 'odp']) {
        const w = codes(loadSlidesDocument(own(`praesentation-objekte.${ext}`), ext))
        assert.equal(w.tables, 1, ext)
        assert.equal(w.groups, 1, ext)
    }
    assert.equal(codes(loadSlidesDocument(own('praesentation-formatiert.pptx'), 'pptx')).transitions, 2)
    // Jede Warnung hat einen kurzen Code und eine Anzahl oder nichts
    for (const file of allFiles()) {
        for (const w of open(file).warnings) {
            assert.match(w.code, /^[a-z]{3,12}$/)
            assert.ok(w.count === undefined || (Number.isInteger(w.count) && w.count > 0))
        }
    }
})

test('Nicht bearbeitbare Inhalte bleiben beim Speichern byte-identisch', () => {
    const cases = [
        ['poi/bar-chart.pptx', 'pptx', /^ppt\/(charts|embeddings)\//],
        ['poi/SmartArt.pptx', 'pptx', /^ppt\/diagrams\//],
        ['poi/SampleShow.pptx', 'pptx', /^ppt\/(notesSlides|notesMasters|slideMasters|slideLayouts|theme)\//],
        ['libreoffice/bar-chart.odp', 'odp', /^(Object 1\/|ObjectReplacements\/Object 1$|styles\.xml|settings\.xml)/],
        ['libreoffice/SampleShow.odp', 'odp', /^(styles\.xml|meta\.xml|settings\.xml)/],
    ]
    for (const [path, ext, pattern] of cases) {
        const bytes = fixture(path)
        const doc = loadSlidesDocument(bytes, ext)
        const target = pickParagraph(doc)
        if (target) {
            const p = doc.slides[target.slide].shapes[target.shape].paragraphs[target.para]
            doc.setParagraphText(target.slide, target.shape, target.para, p.text + ' erweitert')
        }
        doc.duplicateSlide(0)
        doc.moveShape(0, 0, { x: doc.slides[0].shapes[0].x + 5 })
        const diff = compareParts(bytes, doc.toBytes())
        const protectedParts = [...diff.identical, ...diff.different, ...diff.equivalent, ...diff.removed].filter((n) => pattern.test(n))
        assert.ok(protectedParts.length > 0, path + ': geschützte Teile vorhanden')
        for (const name of protectedParts) {
            if (ext === 'pptx' && name.startsWith('ppt/notesSlides/') && diff.removed.includes(name)) assert.fail(name)
            assert.ok(diff.identical.includes(name), `${path}: ${name} muss unverändert bleiben`)
        }
    }
})

test('Vererbte Lage von Platzhaltern (layouts.pptx, WithMaster.pptx, SampleShow.pptx)', () => {
    for (const name of ['layouts.pptx', 'WithMaster.pptx', 'SampleShow.pptx', '60042.pptx']) {
        const doc = loadSlidesDocument(fixture('poi/' + name), 'pptx')
        let inherited = 0
        for (const slide of doc.slides) {
            for (const shape of slide.shapes) {
                if (!shape.inherited) continue
                inherited++
                assert.ok(shape.w > 20 && shape.h > 10, `${name}: ${shape.name} hat Größe`)
                assert.ok(shape.x >= -1 && shape.y >= -1 && shape.x + shape.w <= doc.width + 1 && shape.y + shape.h <= doc.height + 1,
                    `${name}: ${shape.name} (${shape.x},${shape.y},${shape.w},${shape.h}) liegt in der Folie`)
            }
        }
        if (name === 'layouts.pptx' || name === 'SampleShow.pptx') assert.ok(inherited > 0, name + ': geerbte Lage vorhanden')
    }
    // SampleShow: Titel steht oben, Untertitel darunter (Maße aus dem Layout)
    const show = loadSlidesDocument(fixture('poi/SampleShow.pptx'), 'pptx')
    const [title, sub] = show.slides[0].shapes
    assert.ok(title.inherited && sub.inherited)
    assert.ok(title.y < sub.y)
    assert.ok(Math.abs(title.x + title.w / 2 - show.width / 2) < 5, 'Titel mittig')
})

test('Vererbte Lage wird beim Verschieben als eigene Lage eingetragen', () => {
    const bytes = fixture('poi/SampleShow.pptx')
    const doc = loadSlidesDocument(bytes, 'pptx')
    const title = doc.slides[0].shapes[0]
    assert.equal(title.inherited, true)
    doc.moveShape(0, 0, { x: title.x + 12, y: title.y + 7 })
    const again = loadSlidesDocument(doc.toBytes(), 'pptx')
    const moved = again.slides[0].shapes[0]
    assert.equal(moved.inherited, false)
    assert.ok(Math.abs(moved.x - (title.x + 12)) < 0.1 && Math.abs(moved.y - (title.y + 7)) < 0.1)
    assert.ok(Math.abs(moved.w - title.w) < 0.1 && Math.abs(moved.h - title.h) < 0.1)
    // Die zweite Form und die zweite Folie sind unberührt
    assert.equal(again.slides[0].shapes[1].inherited, true)
    const diff = compareParts(bytes, doc.toBytes())
    assert.deepEqual(diff.different, ['ppt/slides/slide1.xml'])
})

test('Vererbte Textformate: Größe, Farbe und Schrift kommen aus Layout, Master und Thema', () => {
    const doc = loadSlidesDocument(fixture('poi/SampleShow.pptx'), 'pptx')
    const title = doc.slides[0].shapes[0].paragraphs[0]
    assert.ok(title.runs[0].size >= 36, 'Titel groß (aus dem Master): ' + title.runs[0].size)
    assert.match(title.runs[0].color, /^#[0-9a-f]{6}$/)
    assert.ok(title.runs[0].font, 'Schrift aus dem Thema')
    const italic = doc.slides[0].shapes[1].paragraphs[2].runs[0]
    assert.equal(italic.italic, true)
    assert.equal(italic.color, '#92d050')
    const bullets = loadSlidesDocument(fixture('poi/SampleShow.pptx'), 'pptx').slides[1].shapes[1].paragraphs
    assert.ok(bullets.every((p) => p.bullet), 'Aufzählungszeichen aus dem Master')
})

test('Hintergründe und Bilder', () => {
    const bg = loadSlidesDocument(fixture('poi/backgrounds.pptx'), 'pptx')
    assert.ok(bg.slides.some((s) => s.background), 'Hintergrund gefunden')
    for (const ext of ['pptx', 'odp']) {
        const doc = loadSlidesDocument(own(`praesentation-objekte.${ext}`), ext)
        const image = doc.slides[0].shapes.find((s) => s.kind === 'image')
        assert.equal(image.image.mime, 'image/png')
        assert.deepEqual([...image.image.bytes.slice(0, 4)], [0x89, 0x50, 0x4e, 0x47])
        assert.ok(image.w > 100 && image.h > 80)
        const group = doc.slides[0].shapes.find((s) => s.kind === 'group')
        assert.deepEqual(group.children.map((c) => c.paragraphs[0].text), ['Gruppe A', 'Gruppe B'])
        const table = doc.slides[0].shapes.find((s) => s.kind === 'table')
        assert.deepEqual(table.rows.map((r) => r.map((c) => c.text)), [['A1', 'B1'], ['A2', 'B2']])
        // Gruppe verschieben (PPTX: Kinder folgen über chOff/chExt), Rest unverändert
        if (ext === 'pptx') {
            const gi = doc.slides[0].shapes.indexOf(group)
            doc.moveShape(0, gi, { x: group.x + 20, y: group.y + 10 })
            const moved = loadSlidesDocument(doc.toBytes(), ext).slides[0].shapes[gi]
            assert.ok(Math.abs(moved.x - group.x - 20) < 0.1)
            assert.ok(Math.abs(moved.children[0].x - group.children[0].x - 20) < 0.2, 'Kinder folgen der Gruppe')
        }
    }
})

test('Bild löschen räumt die Bilddatei mit auf, wenn sonst niemand sie braucht', () => {
    const bytes = own('praesentation-objekte.pptx')
    const doc = loadSlidesDocument(bytes, 'pptx')
    const i = doc.slides[0].shapes.findIndex((s) => s.kind === 'image')
    doc.deleteShape(0, i)
    const diff = compareParts(bytes, doc.toBytes())
    assert.ok(diff.removed.some((n) => n.startsWith('ppt/media/')), 'Bild entfernt')
    assert.ok(!doc.slides[0].shapes.some((s) => s.kind === 'image'))
    // Die Gegenprobe: ODP
    const odp = loadSlidesDocument(own('praesentation-objekte.odp'), 'odp')
    const j = odp.slides[0].shapes.findIndex((s) => s.kind === 'image')
    odp.deleteShape(0, j)
    assert.ok(compareParts(own('praesentation-objekte.odp'), odp.toBytes()).removed.some((n) => n.startsWith('Pictures/')))
})

test('Fehler: kaputte und fremde Dateien werden abgelehnt, nicht verstanden', () => {
    assert.throws(() => loadSlidesDocument(new Uint8Array([1, 2, 3]), 'pptx'), (e) => e.code === 'not_a_package')
    assert.throws(() => loadSlidesDocument(fixture('poi/SampleDoc.docx'), 'pptx'), (e) => e.code === 'not_a_presentation')
    assert.throws(() => loadSlidesDocument(fixture('libreoffice/SampleDoc.odt'), 'odp'), (e) => e.code === 'not_a_presentation')
    assert.throws(() => loadSlidesDocument(fixture('poi/SampleShow.pptx'), 'xyz'), (e) => e.code === 'unsupported_format')
    assert.ok(extOf({ name: 'a.PPTX' }) === 'pptx')
})

test('PPTX-Abschnitte (p14:sectionLst) bleiben bei Folienoperationen stimmig', () => {
    const P14 = 'http://schemas.microsoft.com/office/powerpoint/2010/main'
    const bytes = fixture('poi/layouts.pptx')
    // Abschnitte nachträglich in die Datei einbauen: zwei Abschnitte über die zehn Folien
    const pkg = openPackage(bytes)
    let xml = pkg.readText('ppt/presentation.xml')
    const ids = [...xml.matchAll(/<p:sldId id="(\d+)"/g)].map((m) => m[1])
    assert.ok(ids.length >= 6)
    const list = (from, to) => ids.slice(from, to).map((id) => `<p14:sldId id="${id}"/>`).join('')
    const ext = `<p:extLst><p:ext uri="{521415D9-36F7-43E2-AB2F-B90AF26B5E84}"><p14:sectionLst xmlns:p14="${P14}">`
        + `<p14:section name="Eins" id="{11111111-1111-1111-1111-111111111111}"><p14:sldIdLst>${list(0, 4)}</p14:sldIdLst></p14:section>`
        + `<p14:section name="Zwei" id="{22222222-2222-2222-2222-222222222222}"><p14:sldIdLst>${list(4)}</p14:sldIdLst></p14:section>`
        + '</p14:sectionLst></p:ext></p:extLst>'
    xml = xml.includes('<p:extLst>') ? xml.replace('<p:extLst>', ext.replace('</p:extLst>', '').replace('<p:extLst>', '<p:extLst>')) : xml.replace('</p:presentation>', ext + '</p:presentation>')
    pkg.write('ppt/presentation.xml', xml)
    const prepared = pkg.save()

    const doc = loadSlidesDocument(prepared, 'pptx')
    const check = (bytesOut) => {
        const root = parseXml(openPackage(bytesOut).readText('ppt/presentation.xml')).documentElement
        const main = [...root.getElementsByTagNameNS(NS.p, 'sldId')].map((e) => e.getAttribute('id'))
        const sections = [...root.getElementsByTagNameNS(P14, 'sldId')].map((e) => e.getAttribute('id'))
        assert.deepEqual([...sections].sort(), [...main].sort(), 'jede Folie steht in genau einem Abschnitt')
        assert.equal(new Set(sections).size, sections.length)
        // Reihenfolge in den Abschnitten entspricht der Hauptliste
        assert.deepEqual(sections, main)
        assert.deepEqual(packageProblems(bytesOut, 'pptx'), packageProblems(prepared, 'pptx'))
    }
    doc.duplicateSlide(3)
    check(doc.toBytes())
    doc.moveSlide(0, 5)
    check(doc.toBytes())
    doc.moveSlide(6, 0)
    check(doc.toBytes())
    doc.addSlide(4)
    check(doc.toBytes())
    doc.deleteSlide(2)
    doc.deleteSlide(0)
    check(doc.toBytes())
})
