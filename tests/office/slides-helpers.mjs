// tests/office/slides-helpers.mjs
//
// Gemeinsame Helfer der Präsentations-Tests: Dateiauswahl, Paketprüfung
// (alle Verweise zeigen auf vorhandene Teile, Inhaltsarten vollständig, keine
// verwaisten Folienteile) und Absatz-Suche.

import { openPackage } from '../../src/core/lib/office/package.js'
import { NS, parseXml, kids, kid, descendants } from '../../src/core/lib/office/xml.js'
import { loadSlidesDocument } from '../../src/core/lib/office/slides-load.js'
import { fixtures, load } from './helpers.mjs'

export const allFiles = () => [...fixtures('pptx'), ...fixtures('odp')]
export const extOf = (file) => file.name.split('.').pop().toLowerCase()
export const open = (file) => loadSlidesDocument(load(file.path), extOf(file))

function resolve(base, target) {
    if (target.startsWith('/')) return target.slice(1)
    const parts = base.split('/')
    parts.pop()
    for (const seg of target.split('/')) {
        if (seg === '..') parts.pop()
        else if (seg !== '.' && seg !== '') parts.push(seg)
    }
    return parts.join('/')
}

/** Alle Auffälligkeiten eines Pakets als Liste von Texten (leer = in sich stimmig) */
export function packageProblems(bytes, ext) {
    const pkg = openPackage(bytes)
    const problems = []
    if (ext === 'odp') {
        const manifest = pkg.readText('META-INF/manifest.xml')
        const listed = [...manifest.matchAll(/manifest:full-path="([^"]*)"/g)].map((m) => m[1])
        for (const path of listed) {
            if (path === '/') continue
            if (!pkg.has(path) && !pkg.names().some((n) => n.startsWith(path))) problems.push('Manifest verweist auf fehlenden Teil: ' + path)
        }
        for (const name of pkg.names()) {
            if (name === 'mimetype' || name === 'META-INF/manifest.xml' || name.endsWith('/')) continue
            if (!listed.includes(name)) problems.push('Teil fehlt im Manifest: ' + name)
        }
        const content = parseXml(pkg.readText('content.xml'))
        const names = descendants(content.documentElement, NS.draw, 'page').filter((p) => p.parentNode.localName === 'presentation').map((p) => p.getAttributeNS(NS.draw, 'name'))
        if (new Set(names).size !== names.length) problems.push('Folienname doppelt')
        const text = pkg.readText('content.xml')
        for (const m of text.matchAll(/xlink:href="([^"#:]+)"/g)) {
            const href = m[1].replace(/^\.\//, '')
            if (!pkg.has(href) && !pkg.names().some((n) => n.startsWith(href + '/'))) problems.push('Verweis ins Leere: ' + href)
        }
        return problems
    }
    // PPTX
    const types = parseXml(pkg.readText('[Content_Types].xml'))
    const defaults = new Set(kids(types.documentElement, NS.ct, 'Default').map((d) => d.getAttribute('Extension').toLowerCase()))
    const overrides = new Set(kids(types.documentElement, NS.ct, 'Override').map((o) => o.getAttribute('PartName').slice(1)))
    for (const o of overrides) if (!pkg.has(o)) problems.push('Inhaltsart für fehlenden Teil: ' + o)
    for (const name of pkg.names()) {
        if (name === '[Content_Types].xml' || name.endsWith('/')) continue
        const ext2 = name.split('.').pop().toLowerCase()
        if (!overrides.has(name) && !defaults.has(ext2)) problems.push('Inhaltsart fehlt: ' + name)
    }
    const targets = new Map()
    for (const name of pkg.names()) {
        if (!name.endsWith('.rels')) continue
        const base = name.replace(/_rels\/([^/]*)\.rels$/, '$1')
        const text = pkg.readText(name)
        for (const m of text.matchAll(/<Relationship\b[^>]*>/g)) {
            if (/TargetMode="External"/.test(m[0])) continue
            const t = /Target="([^"]*)"/.exec(m[0])[1]
            const full = resolve(name.startsWith('_rels/') ? '' : base, t)
            if (!pkg.has(full)) problems.push(`Beziehung zeigt ins Leere: ${name} → ${full}`)
            targets.set(full, (targets.get(full) || 0) + 1)
        }
        const owner = name.startsWith('_rels/') ? null : base
        if (owner && !pkg.has(owner)) problems.push('Beziehungsdatei ohne Teil: ' + name)
    }
    for (const name of pkg.names()) {
        if (/^ppt\/(slides|notesSlides|charts|diagrams|embeddings)\/[^/]+$/.test(name) && !targets.has(name)) problems.push('Verwaister Teil: ' + name)
        if (/^ppt\/notesSlides\/[^/]+\.xml$/.test(name) && targets.get(name) > 1) problems.push('Notizfolie mehrfach verknüpft: ' + name)
    }
    const pres = parseXml(pkg.readText('ppt/presentation.xml'))
    const presRels = new Map([...pkg.readText('ppt/_rels/presentation.xml.rels').matchAll(/<Relationship\b[^>]*>/g)].map((m) => [/Id="([^"]*)"/.exec(m[0])[1], /Target="([^"]*)"/.exec(m[0])[1]]))
    const ids = []
    const seen = new Set()
    for (const s of kids(kid(pres.documentElement, NS.p, 'sldIdLst'), NS.p, 'sldId')) {
        const id = Number(s.getAttribute('id'))
        ids.push(String(id))
        if (id < 256 || seen.has(id)) problems.push('Folien-Id ungültig oder doppelt: ' + id)
        seen.add(id)
        if (!presRels.has(s.getAttributeNS(NS.r, 'id'))) problems.push('Folie ohne Beziehung: ' + id)
    }
    for (const e of descendants(pres.documentElement, 'http://schemas.microsoft.com/office/powerpoint/2010/main', 'sldId')) {
        if (!ids.includes(e.getAttribute('id'))) problems.push('Abschnitt verweist auf fehlende Folie: ' + e.getAttribute('id'))
    }
    return problems
}

/**
 * Einen Absatz mit möglichst viel Text und möglichst vielen Läufen finden.
 *
 * @returns {{slide:number, shape:number, para:number}|null}
 */
export function pickParagraph(doc, minLen = 4) {
    let best = null
    doc.slides.forEach((slide, si) => {
        slide.shapes.forEach((shape, hi) => {
            if (shape.kind !== 'text' || !shape.editable) return
            shape.paragraphs.forEach((p, pi) => {
                const textRuns = p.runs.filter((r) => r.type === 'text' && r.len > 0).length
                if (p.text.length < minLen || /[￼\v]/.test(p.text)) return
                const score = textRuns * 1000 + p.text.length
                if (!best || score > best.score) best = { slide: si, shape: hi, para: pi, score }
            })
        })
    })
    return best
}

/** Anzahl der Absätze (a:p bzw. text:p) in Dokumentreihenfolge für DOM-Vergleiche */
export function paragraphElements(root, ext) {
    return ext === 'odp' ? descendants(root, NS.text, 'p') : descendants(root, NS.a, 'p')
}
