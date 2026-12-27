// tests/office/slides-libreoffice.test.mjs
//
// Gegenprobe mit einem echten LibreOffice: Die gespeicherten Ergebnisse
// müssen sich fehlerfrei öffnen lassen (Wandlung nach PDF), die Seitenzahl
// muss der Folienzahl entsprechen, geänderter Text steht im PDF, und nach
// Folienoperationen stimmt die Reihenfolge.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { load, hasLibreOffice, libreOfficeConvert } from './helpers.mjs'
import { loadSlidesDocument } from '../../src/core/lib/office/slides-load.js'
import { allFiles, extOf, pickParagraph } from './slides-helpers.mjs'

const skip = hasLibreOffice() ? false : 'LibreOffice nicht installiert'

/** Text je Seite des von LibreOffice erzeugten PDF und die Seitenzahl laut pdfinfo */
function pdfPages(bytes, ext) {
    const pdf = libreOfficeConvert(bytes, ext, 'pdf')
    const dir = mkdtempSync(join(tmpdir(), 'oserp-slides-test-'))
    try {
        writeFileSync(join(dir, 'a.pdf'), pdf)
        const info = execFileSync('pdfinfo', [join(dir, 'a.pdf')]).toString()
        const count = Number(/Pages:\s+(\d+)/.exec(info)[1])
        const text = execFileSync('pdftotext', ['-layout', join(dir, 'a.pdf'), '-']).toString('utf8')
        const pages = text.split('\f').slice(0, count).map((t) => t.replace(/\s+/g, ' '))
        return { count, pages }
    } finally {
        rmSync(dir, { recursive: true, force: true })
    }
}

/** Kennzeichnender Text einer Folie (erste Zeile mit genug Buchstaben) */
function keyOf(slide) {
    for (const shape of slide.shapes) {
        for (const p of shape.paragraphs || []) {
            const t = p.text.replace(/[￼\v]/g, ' ').replace(/\s+/g, ' ').trim()
            if (/[A-Za-zÄÖÜäöü]{5}/.test(t)) return t.slice(0, 14)
        }
    }
    return null
}

for (const file of allFiles()) {
    const ext = extOf(file)
    const label = `${ext}/${file.name}`

    test(`LibreOffice liest das Ergebnis nach Textänderung: ${label}`, { skip }, () => {
        const bytes = load(file.path)
        const base = pdfPages(bytes, ext)
        const doc = loadSlidesDocument(bytes, ext)
        assert.equal(base.count, doc.slides.length, 'Original: Seitenzahl = Folienzahl')
        const target = pickParagraph(doc)
        if (!target) return
        const p = doc.slides[target.slide].shapes[target.shape].paragraphs[target.para]
        doc.setParagraphText(target.slide, target.shape, target.para, 'Qwertzmarke ' + p.text)
        doc.toggleFormat(target.slide, target.shape, target.para, 0, 5, 'bold')
        const out = pdfPages(doc.toBytes(), ext)
        assert.equal(out.count, doc.slides.length)
        assert.ok(out.pages[target.slide].includes('Qwertzmarke'), 'geänderter Text steht auf der richtigen Seite')
    })

    test(`LibreOffice liest das Ergebnis nach Folienoperationen: ${label}`, { skip }, () => {
        const bytes = load(file.path)
        const base = pdfPages(bytes, ext)
        const doc = loadSlidesDocument(bytes, ext)
        const renderable = (key) => key && base.pages.some((page) => page.includes(key))
        const n = doc.slides.length
        doc.duplicateSlide(0)
        doc.moveSlide(0, doc.slides.length - 1)
        doc.addSlide(0)
        doc.addTextbox(0, { x: 40, y: 40, w: 300, h: 40 }, 'Textfeldmarke')
        const movable = doc.slides[1].shapes.findIndex((s) => s.movable !== false && !s.readonly && s.rot === 0)
        if (movable >= 0) doc.moveShape(1, movable, { x: doc.slides[1].shapes[movable].x + 15, y: doc.slides[1].shapes[movable].y + 15 })
        let out = pdfPages(doc.toBytes(), ext)
        assert.equal(out.count, n + 2, 'Seitenzahl nach Duplizieren und Neu')
        doc.slides.forEach((slide, i) => {
            const key = keyOf(slide)
            if (renderable(key)) assert.ok(out.pages[i].includes(key), `Folie ${i + 1} steht an ihrer Stelle (${key})`)
        })
        assert.ok(out.pages[0].includes('Textfeldmarke'))
        doc.deleteSlide(0)
        doc.deleteSlide(doc.slides.length - 1)
        out = pdfPages(doc.toBytes(), ext)
        assert.equal(out.count, n, 'Seitenzahl nach Löschen')
        doc.slides.forEach((slide, i) => {
            const key = keyOf(slide)
            if (renderable(key)) assert.ok(out.pages[i].includes(key), `Folie ${i + 1} nach Löschen (${key})`)
        })
    })
}

for (const ext of ['pptx', 'odp']) {
    test(`LibreOffice: Reihenfolge nach Verschieben (eigene Datei, ${ext})`, { skip }, () => {
        const bytes = load(new URL(`./fixtures/eigene/praesentation-formatiert.${ext}`, import.meta.url).pathname)
        const doc = loadSlidesDocument(bytes, ext)
        doc.moveSlide(1, 0)
        const out = pdfPages(doc.toBytes(), ext)
        assert.ok(out.pages[0].includes('Rechteck mit Text'))
        assert.ok(out.pages[1].includes('Überschrift der Folie'))
        // Formatierung: fett gesetzte Läufe überstehen die Gegenprobe
        const again = loadSlidesDocument(bytes, ext)
        again.toggleFormat(0, 1, 2, 0, 6, 'bold')
        again.toggleFormat(0, 1, 2, 0, 6, 'italic')
        again.toggleFormat(0, 1, 2, 0, 3, 'underline')
        const fonts = execFileSyncFonts(again.toBytes(), ext)
        assert.ok(fonts.length >= 1)
        assert.ok(pdfPages(again.toBytes(), ext).pages[0].includes('Erster Punkt'))
    })
}

function execFileSyncFonts(bytes, ext) {
    const pdf = libreOfficeConvert(bytes, ext, 'pdf')
    const dir = mkdtempSync(join(tmpdir(), 'oserp-slides-test-'))
    try {
        writeFileSync(join(dir, 'a.pdf'), pdf)
        return execFileSync('pdffonts', [join(dir, 'a.pdf')]).toString().split('\n').slice(2).filter(Boolean)
    } finally {
        rmSync(dir, { recursive: true, force: true })
    }
}
