// src/core/lib/office/slides-core.js
//
// Gemeinsamer Kern der Präsentations-Editoren (PPTX und ODP): Verlauf
// (Rückgängig/Wiederherstellen), Zwischenspeicher für XML-Teile und die
// Absatz-Logik, die für beide Formate gleich ist.
//
// Grundsatz: Der Editor ändert nur das, was der Benutzer anfasst. Jede
// Änderung läuft als kleine Operation durch _transact(): vorher und nachher
// wird der Zustand der Paketteile festgehalten (nur Verweise auf die
// Byte-Felder, kein Kopieren), darauf beruht Rückgängig/Wiederherstellen.
//
// Läuft im Browser und unter Node (Tests: tests/office/slides-*.test.mjs).

import { OfficeError } from './package.js'
import { parseXml, serializeXml } from './xml.js'

/** Platzhalter im Absatztext für ein Feld (Foliennummer, Datum …) */
export const FIELD_CHAR = '￼'
/** Platzhalter im Absatztext für einen Zeilenumbruch innerhalb eines Absatzes */
export const BREAK_CHAR = '\v'

/** Gemeinsamer Anfang und gemeinsames Ende zweier Texte; dazwischen liegt die Änderung */
export function diffRange(a, b) {
    const max = Math.min(a.length, b.length)
    let start = 0
    while (start < max && a[start] === b[start]) start++
    let endA = a.length
    let endB = b.length
    while (endA > start && endB > start && a[endA - 1] === b[endB - 1]) { endA--; endB-- }
    return { start, endA, endB }
}

/** MIME-Typ eines Bildes nach Dateiendung (null = nicht im Browser darstellbar) */
export function mimeOf(name) {
    const ext = String(name).toLowerCase().replace(/^.*\./, '')
    return {
        png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', jpe: 'image/jpeg',
        gif: 'image/gif', svg: 'image/svg+xml', webp: 'image/webp', bmp: 'image/bmp',
        avif: 'image/avif',
    }[ext] || null
}

/** Pfad auflösen: Ziel einer Beziehung relativ zum Teil, das sie enthält */
export function resolvePath(basePart, target) {
    if (target.startsWith('/')) return target.slice(1)
    const parts = basePart.split('/')
    parts.pop()
    for (const seg of target.split('/')) {
        if (seg === '..') parts.pop()
        else if (seg !== '.' && seg !== '') parts.push(seg)
    }
    return parts.join('/')
}

function sameMap(a, b) {
    if (a.size !== b.size) return false
    for (const [key, value] of a) if (b.get(key) !== value) return false
    return true
}

/**
 * Bearbeitete Absätze eines Textfelds in das XML schreiben (für beide
 * Formate gleich). Die Formate liefern über `adapter` die Handgriffe:
 * paras(shapeNode), text(unit), setText(unit, text), clone(unit), blank(shapeNode),
 * remove(unit), append(shapeNode, unit).
 *
 * @param {Array<{src:number|null,text:string}>} items neue Absatzliste; src = Nummer des bisherigen Absatzes
 * @returns {boolean} false, wenn nichts zu ändern war
 */
export function applyParagraphItems(adapter, shapeNode, items) {
    const olds = adapter.paras(shapeNode)
    const used = new Set()
    const list = items.map((item) => {
        let src = item.src
        if (src == null || src < 0 || src >= olds.length || used.has(src)) src = null
        else used.add(src)
        return { src, text: item.text }
    })
    if (!list.length) list.push({ src: null, text: '' })
    const texts = olds.map((unit) => adapter.text(unit))
    if (list.length === olds.length && list.every((item, i) => item.src === i && item.text === texts[i])) return false

    // Neue Absätze erben von ihrem Nachbarn (zuerst der davor, sonst der dahinter)
    for (let i = 0; i < list.length; i++) {
        const item = list[i]
        if (item.src != null) continue
        item.from = null
        for (let j = i - 1; j >= 0 && item.from == null; j--) if (list[j].src != null) item.from = list[j].src
        for (let j = i + 1; j < list.length && item.from == null; j++) if (list[j].src != null) item.from = list[j].src
    }
    // Erst alle Kopien aus dem unveränderten Zustand ziehen, dann ändern
    for (const item of list) {
        item.unit = item.src != null ? olds[item.src]
            : item.from != null ? adapter.clone(olds[item.from])
                : adapter.blank(shapeNode)
    }
    for (const item of list) {
        if (adapter.text(item.unit) !== item.text) adapter.setText(item.unit, item.text)
    }
    olds.forEach((unit, i) => { if (!used.has(i)) adapter.remove(unit) })

    // Bestehende Absätze bleiben, wo sie sind; nur neue werden eingefügt
    let prev = null
    for (let i = 0; i < list.length; i++) {
        const unit = list[i].unit
        if (!unit.parentNode) {
            if (prev) prev.parentNode.insertBefore(unit, prev.nextSibling)
            else {
                const next = list.slice(i + 1).find((item) => item.unit.parentNode)
                if (next) next.unit.parentNode.insertBefore(unit, next.unit)
                else adapter.append(shapeNode, unit)
            }
        }
        prev = unit
    }
    return true
}

export class SlidesDocument {
    constructor(pkg, format) {
        this.pkg = pkg
        this.format = format
        /** Foliengröße in Punkt */
        this.width = 0
        this.height = 0
        /** Folien für die Anzeige (reine Daten, ohne XML-Knoten) */
        this.slides = []
        /** Inhalte, die erhalten bleiben, aber nicht (voll) bearbeitbar sind: { code, count?, detail? } */
        this.warnings = []
        /** Zählt jede Änderung des Modells hoch (für die Oberfläche) */
        this.version = 0
        this._doms = new Map()
        this._dirtyParts = new Set()
        this._undo = []
        this._redo = []
        this._savedTop = null
    }

    /** Gibt es ungespeicherte Änderungen? */
    get dirty() {
        return (this._undo[this._undo.length - 1] || null) !== this._savedTop
    }

    get canUndo() { return this._undo.length > 0 }
    get canRedo() { return this._redo.length > 0 }

    /** XML-Teil als (zwischengespeichertes) Dokument */
    xml(name) {
        let entry = this._doms.get(name)
        if (!entry) {
            const text = this.pkg.readText(name)
            if (text == null) return null
            entry = { doc: parseXml(text), text }
            this._doms.set(name, entry)
        }
        return entry.doc
    }

    /** Teil wurde im Speicher geändert und gehört ins Paket zurückgeschrieben */
    touch(name) {
        this._dirtyParts.add(name)
    }

    _flush() {
        for (const name of this._dirtyParts) {
            const entry = this._doms.get(name)
            if (!entry || !this.pkg.has(name)) continue
            const out = serializeXml(entry.doc, entry.text)
            this.pkg.write(name, out)
            entry.text = out
        }
        this._dirtyParts.clear()
    }

    _restore(files) {
        this.pkg.files = new Map(files)
        this._doms.clear()
        this._dirtyParts.clear()
    }

    /**
     * Eine Änderung als Einheit ausführen und im Verlauf ablegen. fn gibt false
     * zurück, wenn nichts zu tun war; wirft fn, bleibt das Paket unverändert.
     */
    _transact(fn) {
        const before = new Map(this.pkg.files)
        let result
        try {
            result = fn()
            if (result !== false) this._flush()
        } catch (err) {
            this._restore(before)
            throw err
        }
        if (result === false) { this._restore(before); return false }
        const after = new Map(this.pkg.files)
        if (sameMap(before, after)) return false
        this._undo.push({ before, after })
        this._redo.length = 0
        this._rebuild()
        return result === undefined ? true : result
    }

    _rebuild() {
        this._buildModel()
        this.version++
    }

    undo() {
        const entry = this._undo.pop()
        if (!entry) return false
        this._restore(entry.before)
        this._redo.push(entry)
        this._rebuild()
        return true
    }

    redo() {
        const entry = this._redo.pop()
        if (!entry) return false
        this._restore(entry.after)
        this._undo.push(entry)
        this._rebuild()
        return true
    }

    /** Der aktuelle Stand gilt als gespeichert */
    markSaved() {
        this._savedTop = this._undo[this._undo.length - 1] || null
    }

    /** Paket als Datei (ohne Änderung: alle Teile Byte für Byte wie das Original) */
    toBytes() {
        this._flush()
        return this.pkg.save()
    }

    // ── Öffentliche Operationen ──────────────────────────────────────────

    /**
     * Absätze eines Textfelds setzen (Ergebnis einer Bearbeitung).
     *
     * @param {number} slide Folie
     * @param {number} shape Form (shape.id)
     * @param {Array<{src:number|null,text:string}>} items neue Absatzliste
     */
    applyParagraphs(slide, shape, items) {
        return this._transact(() => this._applyParagraphs(slide, shape, items))
    }

    /** Text eines einzelnen Absatzes ändern */
    setParagraphText(slide, shape, para, text) {
        const paragraphs = this._paragraphsOf(slide, shape)
        const items = paragraphs.map((p, i) => ({ src: i, text: i === para ? text : p.text }))
        return this.applyParagraphs(slide, shape, items)
    }

    /** Absatz einfügen (nach `after`; -1 = am Anfang) */
    addParagraph(slide, shape, after, text = '') {
        const items = this._paragraphsOf(slide, shape).map((p, i) => ({ src: i, text: p.text }))
        items.splice(after + 1, 0, { src: null, text })
        return this.applyParagraphs(slide, shape, items)
    }

    /** Absatz löschen */
    deleteParagraph(slide, shape, para) {
        const items = this._paragraphsOf(slide, shape).map((p, i) => ({ src: i, text: p.text }))
        items.splice(para, 1)
        return this.applyParagraphs(slide, shape, items)
    }

    /**
     * Fett, kursiv oder unterstrichen für einen Bereich eines Absatzes umschalten.
     *
     * @param {'bold'|'italic'|'underline'} prop
     * @param {boolean} [value] ein/aus erzwingen; ohne Angabe: umschalten
     */
    toggleFormat(slide, shape, para, start, end, prop, value) {
        const current = this.rangeFormat(slide, shape, para, start, end)
        const next = value === undefined ? !current[prop] : !!value
        return this._transact(() => this._setFormat(slide, shape, para, start, end, prop, next))
    }

    /**
     * Fett/kursiv/unterstrichen für mehrere Bereiche (z.B. über mehrere Absätze)
     * in einem Schritt umschalten: ein Rückgängig nimmt alles zurück.
     *
     * @param {Array<{para:number,start:number,end:number}>} ranges
     */
    formatRanges(slide, shape, ranges, prop, value) {
        const parts = ranges.filter((r) => r.end > r.start)
        if (!parts.length) return false
        const all = parts.every((r) => this.rangeFormat(slide, shape, r.para, r.start, r.end)[prop])
        const next = value === undefined ? !all : !!value
        return this._transact(() => {
            let changed = false
            for (const r of parts) if (this._setFormat(slide, shape, r.para, r.start, r.end, prop, next)) changed = true
            return changed
        })
    }

    /** Wie viele der Zeichen im Bereich sind fett/kursiv/unterstrichen? (Zustand = alle) */
    rangeFormat(slide, shape, para, start, end) {
        const p = this.slides[slide]?.shapes[shape]?.paragraphs?.[para]
        const result = { bold: false, italic: false, underline: false }
        if (!p) return result
        const touched = []
        let pos = 0
        let before = null
        for (const run of p.runs) {
            const lo = pos
            const hi = pos + run.len
            pos = hi
            if (run.type !== 'text') continue
            if (start === end) {
                if (lo < start && start <= hi) { touched.length = 0; touched.push(run); before = run; break }
                if (lo === start && !before) touched.push(run)
            } else if (run.len > 0 && lo < end && hi > start) touched.push(run)
        }
        if (!touched.length && p.runs.length) {
            const last = [...p.runs].reverse().find((run) => run.type === 'text')
            if (last) touched.push(last)
        }
        if (!touched.length) return result
        for (const key of ['bold', 'italic', 'underline']) result[key] = touched.every((run) => run[key])
        return result
    }

    /** Form verschieben oder skalieren (Werte in Punkt; fehlende Werte bleiben) */
    moveShape(slide, shape, rect) {
        return this._transact(() => this._moveShape(slide, shape, rect))
    }

    /** Textfeld neu anlegen; liefert die Nummer der neuen Form */
    addTextbox(slide, rect = {}, text = '') {
        let id = -1
        const ok = this._transact(() => { id = this._addTextbox(slide, rect, text) })
        return ok ? id : -1
    }

    deleteShape(slide, shape) {
        return this._transact(() => this._deleteShape(slide, shape))
    }

    duplicateSlide(index) {
        return this._transact(() => this._duplicateSlide(index))
    }

    deleteSlide(index) {
        if (this.slides.length <= 1) throw new OfficeError('last_slide', 'Die letzte Folie lässt sich nicht löschen')
        return this._transact(() => this._deleteSlide(index))
    }

    /** Folie an eine andere Stelle schieben (to = neue Nummer) */
    moveSlide(from, to) {
        if (from === to || from < 0 || to < 0 || from >= this.slides.length || to >= this.slides.length) return false
        return this._transact(() => this._moveSlide(from, to))
    }

    /** Leere Folie hinter `after` einfügen; layout = Schlüssel aus listLayouts() */
    addSlide(after, layout) {
        return this._transact(() => this._addSlide(after, layout))
    }

    _paragraphsOf(slide, shape) {
        const paragraphs = this.slides[slide]?.shapes[shape]?.paragraphs
        if (!paragraphs) throw new OfficeError('shape_not_found', 'Textfeld nicht gefunden')
        return paragraphs
    }
}
