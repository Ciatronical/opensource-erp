// tests/office/korpus.mjs
//
// Massenprüfung der eingebauten Editoren an echten Dateien eines Ordners
// (z.B. dem Datenordner einer Firma). Liest nur — an den Dateien selbst wird
// nichts geändert, alles läuft im Speicher.
//
//   node tests/office/korpus.mjs <Ordner> [<Ordner> …] [--limit 500] [--office 20] [--nur ods,xlsx] [--bericht datei.json]
//
// Je Datei:
//   1. öffnen
//   2. unverändert speichern   → jeder Teil der Datei muss gleich bleiben
//   3. eine Stelle ändern, speichern, neu öffnen → die Änderung muss da sein,
//      geändert sein darf nur der Teil mit dem Inhalt
//   4. bei --office N je Format für N zufällige Dateien: LibreOffice öffnet das
//      Ergebnis und zeigt die Änderung
//
// --limit begrenzt die Dateien je Format (gleichmäßig über den Ordner verteilt),
// gleiche Dateien (gleicher Inhalt) werden nur einmal geprüft.

import { readdirSync, readFileSync, statSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { join, extname } from 'node:path'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import { loadDocx } from '../../src/core/lib/office/text-docx.js'
import { loadOdt } from '../../src/core/lib/office/text-odt.js'
import { createTextSchema } from '../../src/core/lib/office/text-schema.js'
import { loadSheetDocument } from '../../src/core/lib/office/sheet-load.js'
import { loadSlidesDocument } from '../../src/core/lib/office/slides-load.js'
import { compareParts, hasLibreOffice, libreOfficeConvert } from './helpers.mjs'

const ALL_KINDS = { docx: 'text', odt: 'text', xlsx: 'sheet', ods: 'sheet', pptx: 'slides', odp: 'slides' }
const MAIN_PART = { docx: ['word/document.xml'], odt: ['content.xml', 'styles.xml'] }
const MARKER = 'QXZ4711'
const MAX_BYTES = 40 * 1024 * 1024

const args = process.argv.slice(2)
const option = (name, fallback) => {
    const at = args.indexOf('--' + name)
    if (at < 0) return fallback
    const value = args[at + 1]
    args.splice(at, 2)
    return value
}
// --nur ods,xlsx: nur diese Formate
const onlyFormats = option('nur', null)
const KINDS = onlyFormats ? Object.fromEntries(Object.entries(ALL_KINDS).filter(([ext]) => onlyFormats.split(',').includes(ext))) : ALL_KINDS
const limit = Number(option('limit', 0)) || 0
const officeChecks = Number(option('office', 0)) || 0
const reportFile = option('bericht', null)
const roots = args
if (!roots.length) {
    console.error('Aufruf: node tests/office/korpus.mjs <Ordner> [--limit N] [--office N] [--bericht datei.json]')
    process.exit(2)
}

const schema = createTextSchema({ token: 'korpus' })

/** Dokument so, wie der Editor es zurückgibt: einmal durch das Schema */
function throughSchema(content) {
    const node = schema.nodeFromJSON(content)
    node.check()
    return node.toJSON()
}

/** Alle Dateien der Ordner mit passender Endung */
function collect(dir, found) {
    let entries
    try { entries = readdirSync(dir, { withFileTypes: true }) } catch { return }
    for (const entry of entries) {
        if (entry.name.startsWith('.')) continue
        const path = join(dir, entry.name)
        if (entry.isDirectory()) collect(path, found)
        else if (entry.isFile()) {
            const ext = extname(entry.name).slice(1).toLowerCase()
            // Sperrdateien von LibreOffice/Word auslassen
            if (KINDS[ext] && !entry.name.startsWith('~$')) (found[ext] ||= []).push(path)
        }
    }
}

/** Gleichmäßig verteilte Auswahl von höchstens n Einträgen */
function spread(list, n) {
    if (!n || list.length <= n) return list
    const step = list.length / n
    return Array.from({ length: n }, (_, i) => list[Math.floor(i * step)])
}

class Problem extends Error {
    constructor(step, message) {
        super(message)
        this.step = step
    }
}

const identical = (diff) => !diff.different.length && !diff.added.length && !diff.removed.length && !diff.equivalent.length

/** LibreOffice druckt die Datei; liefert den Text der PDF ohne Leerraum */
function printedText(bytes, ext) {
    const pdf = libreOfficeConvert(bytes, ext, 'pdf')
    const dir = mkdtempSync(join(tmpdir(), 'oserp-korpus-'))
    try {
        writeFileSync(join(dir, 'a.pdf'), pdf)
        return execFileSync('pdftotext', [join(dir, 'a.pdf'), '-'], { stdio: 'pipe', maxBuffer: 256 * 1024 * 1024 }).toString('utf8').replace(/\s+/g, '')
    } finally {
        rmSync(dir, { recursive: true, force: true })
    }
}

/** Erster Absatz mit Text, beliebig tief (auch in Tabellen und Textrahmen) */
function firstTextParagraph(node) {
    for (const child of node.content || []) {
        if (child.type === 'paragraph') {
            if ((child.content || []).some((item) => item.type === 'text' && item.text.trim().length > 2)) return child
            continue
        }
        const inner = firstTextParagraph(child)
        if (inner) return inner
    }
    return null
}

function allText(node) {
    let text = ''
    for (const child of node.content || []) text += child.type === 'text' ? child.text : allText(child)
    return text
}

function checkText(bytes, ext, withOffice) {
    const open = ext === 'docx' ? loadDocx : loadOdt
    let doc
    try { doc = open(bytes) } catch (error) { throw new Problem('öffnen', (error.code || '') + ' ' + error.message) }
    let content
    try { content = throughSchema(doc.content) } catch (error) { throw new Problem('schema', error.message) }

    let diff = compareParts(bytes, doc.save(content))
    if (!identical(diff)) throw new Problem('unverändert', 'geändert: ' + [...diff.different, ...diff.equivalent, ...diff.added, ...diff.removed].join(', '))

    const paragraph = firstTextParagraph(content)
    const info = { warnings: doc.warnings.map((w) => w.code) }
    if (!paragraph) return { ...info, note: 'kein bearbeitbarer Text' }
    const last = [...paragraph.content].reverse().find((item) => item.type === 'text')
    last.text += ' ' + MARKER
    const expected = allText(content)

    let saved
    try { saved = doc.save(throughSchema(content)) } catch (error) { throw new Problem('speichern', error.message) }
    diff = compareParts(bytes, saved)
    const foreign = [...diff.different, ...diff.added, ...diff.removed].filter((part) => !MAIN_PART[ext].includes(part))
    if (foreign.length) throw new Problem('ändern', 'fremde Teile geändert: ' + foreign.join(', '))
    if (!diff.different.includes(MAIN_PART[ext][0])) throw new Problem('ändern', 'Hauptteil nicht geändert')

    let again
    try { again = throughSchema(open(saved).content) } catch (error) { throw new Problem('neu öffnen', error.message) }
    const got = allText(again)
    if (got !== expected) {
        let at = 0
        while (at < got.length && got[at] === expected[at]) at++
        throw new Problem('neu öffnen', `Text weicht ab bei Zeichen ${at}: erwartet „${expected.slice(at, at + 40)}“, gelesen „${got.slice(at, at + 40)}“`)
    }
    // Noch einmal unverändert speichern: die geschriebene Datei ist in sich stimmig
    const reopened = open(saved)
    diff = compareParts(saved, reopened.save(throughSchema(reopened.content)))
    if (!identical(diff)) throw new Problem('zweites Speichern', 'geändert: ' + [...diff.different, ...diff.equivalent].join(', '))

    if (withOffice) {
        let printed
        try { printed = printedText(saved, ext) } catch (error) { throw new Problem('LibreOffice', error.message.split('\n')[0]) }
        if (!printed.includes(MARKER)) return { ...info, office: 'Änderung im Ausdruck nicht gefunden' }
        return { ...info, office: 'ok' }
    }
    return info
}

function checkSheet(bytes, ext, withOffice) {
    let doc
    try { doc = loadSheetDocument(bytes, ext, { locale: 'de' }) } catch (error) { throw new Problem('öffnen', (error.code || '') + ' ' + error.message) }
    let diff = compareParts(bytes, doc.toBytes())
    if (!identical(diff)) throw new Problem('unverändert', 'geändert: ' + [...diff.different, ...diff.equivalent, ...diff.added, ...diff.removed].join(', '))

    const info = { warnings: doc.getWarnings().map((w) => w.code) }
    const sheet = doc.sheets.find((s) => !s.readOnly && !s.hidden)
    if (!sheet) return { ...info, note: 'kein bearbeitbares Blatt' }
    // Stand vor der Änderung festhalten (nur Werte und Formeln: große Tabellen sollen nicht doppelt im Speicher liegen)
    const before = doc.sheets.map((s) => ({ name: s.name, cells: [...s.cells].map(([key, cell]) => [key, cell.v, cell.f || '']) }))
    const index = sheet.index
    // Freie Zelle unter den Daten — und unter jedem verbundenen Bereich (dessen verdeckte Zellen sind zu Recht gesperrt)
    const row = Math.max(sheet.maxRow, ...sheet.merges.map((m) => m.row + m.rowSpan - 1)) + 2
    const result = doc.setCell(index, row, 0, '4711,25')
    if (result && result.ok === false) throw new Problem('ändern', 'Eingabe abgelehnt: ' + (result.code || JSON.stringify(result)))
    let saved
    try { saved = doc.toBytes() } catch (error) { throw new Problem('speichern', error.message) }
    doc = null
    let again
    try { again = loadSheetDocument(saved, ext, { locale: 'de' }) } catch (error) { throw new Problem('neu öffnen', error.message) }
    const value = again.getCell(index, row, 0)?.v
    if (value !== 4711.25) throw new Problem('neu öffnen', 'Zelle enthält ' + JSON.stringify(value))
    // Alle übrigen Zellen haben denselben Wert und dieselbe Formel wie vorher
    const same = (a, b) => a === b || (typeof a === 'number' && typeof b === 'number' && Math.abs(a - b) <= 1e-9 * Math.max(1, Math.abs(a))) || JSON.stringify(a) === JSON.stringify(b)
    before.forEach((s, i) => {
        const other = again.sheets[i]
        if (!other || other.name !== s.name) throw new Problem('neu öffnen', 'Blatt fehlt: ' + s.name)
        for (const [key, v, f] of s.cells) {
            const now = other.cells.get(key)
            if (!now || !same(now.v, v) || (now.f || '') !== f) {
                throw new Problem('neu öffnen', `Zelle ${s.name}!${key} weicht ab: ${JSON.stringify(v)} → ${JSON.stringify(now?.v)}`)
            }
        }
    })
    again = null
    if (withOffice && index === 0) {
        let csv
        try { csv = libreOfficeConvert(saved, ext, 'csv').toString('utf8') } catch (error) { throw new Problem('LibreOffice', error.message.split('\n')[0]) }
        if (!/4711[.,]25/.test(csv)) return { ...info, office: 'Änderung nicht gefunden' }
        return { ...info, office: 'ok' }
    }
    return info
}

function checkSlides(bytes, ext, withOffice) {
    let doc
    try { doc = loadSlidesDocument(bytes, ext) } catch (error) { throw new Problem('öffnen', (error.code || '') + ' ' + error.message) }
    let diff = compareParts(bytes, doc.toBytes())
    if (!identical(diff)) throw new Problem('unverändert', 'geändert: ' + [...diff.different, ...diff.equivalent, ...diff.added, ...diff.removed].join(', '))
    const info = { warnings: doc.warnings.map((w) => w.code) }
    let target = null
    doc.slides.some((slide, s) => slide.shapes.some((shape, sh) => (shape.paragraphs || []).some((para, p) => {
        if (shape.readOnly || !(para.text || '').trim()) return false
        target = { s, sh, p, text: para.text }
        return true
    })))
    if (!target) return { ...info, note: 'kein bearbeitbarer Text' }
    const ok = doc.setParagraphText(target.s, target.sh, target.p, target.text + ' ' + MARKER)
    if (ok === false) return { ...info, note: 'Absatz nicht änderbar' }
    const saved = doc.toBytes()
    const again = loadSlidesDocument(saved, ext)
    const text = again.slides[target.s]?.shapes[target.sh]?.paragraphs?.[target.p]?.text || ''
    if (!text.includes(MARKER)) throw new Problem('neu öffnen', 'Änderung fehlt')
    if (withOffice) {
        let printed
        try { printed = printedText(saved, ext) } catch (error) { throw new Problem('LibreOffice', error.message.split('\n')[0]) }
        return { ...info, office: printed.includes(MARKER) ? 'ok' : 'Änderung im Ausdruck nicht gefunden' }
    }
    return info
}

const CHECKS = { text: checkText, sheet: checkSheet, slides: checkSlides }

const found = {}
for (const root of roots) collect(root, found)
const office = officeChecks > 0 && hasLibreOffice()
const report = { formats: {}, problems: [], office: [], refused: [] }
const seen = new Set()

for (const ext of Object.keys(KINDS)) {
    const all = found[ext] || []
    if (!all.length) continue
    const chosen = spread(all, limit)
    const stats = { gefunden: all.length, geprüft: 0, doppelt: 0, ok: 0, fehler: 0, ohneText: 0, geschützt: 0, office: 0, officeOk: 0, warnungen: {} }
    // Welche Dateien LibreOffice gegenliest: gleichmäßig verteilt
    const officeEvery = office ? Math.max(1, Math.floor(chosen.length / officeChecks)) : 0
    let index = 0
    for (const path of chosen) {
        index++
        let bytes
        try {
            if (statSync(path).size > MAX_BYTES) continue
            bytes = new Uint8Array(readFileSync(path))
        } catch { continue }
        const hash = createHash('sha1').update(bytes).digest('hex')
        if (seen.has(hash)) { stats.doppelt++; continue }
        seen.add(hash)
        stats.geprüft++
        if (process.env.KORPUS_SPUR) console.error('→ ' + path + ' (' + bytes.length + ' Bytes)')
        const withOffice = office && stats.office < officeChecks && index % officeEvery === 0
        try {
            const info = CHECKS[KINDS[ext]](bytes, ext, withOffice)
            stats.ok++
            if (info.note) stats.ohneText++
            for (const code of info.warnings || []) stats.warnungen[code] = (stats.warnungen[code] || 0) + 1
            if (info.office) {
                stats.office++
                if (info.office === 'ok') stats.officeOk++
                else report.office.push({ path, ext, result: info.office })
            }
        } catch (error) {
            const step = error instanceof Problem ? error.step : 'absturz'
            // Kennwortgeschützte oder kaputte Dateien sind kein Fehler des Editors: er lehnt sie sauber ab
            const refused = step === 'öffnen' && /not_a_package|encrypted|not_docx|not_odt|not_a_spreadsheet|not_a_presentation|unsupported_format/.test(error.message)
            if (refused) {
                stats.geschützt++
                stats.ok++
                report.refused.push({ path, ext, message: error.message })
                continue
            }
            stats.fehler++
            report.problems.push({ path, ext, step, message: error.message, stack: step === 'absturz' ? String(error.stack).split('\n').slice(0, 6).join('\n') : undefined })
        }
        if (stats.geprüft % 200 === 0) console.error(`${ext}: ${stats.geprüft} …`)
    }
    report.formats[ext] = stats
    console.log(`${ext}: ${stats.gefunden} gefunden, ${stats.geprüft} geprüft (${stats.doppelt} doppelt), ${stats.ok} in Ordnung, ${stats.fehler} Fehler`
        + `, ${stats.ohneText} ohne bearbeitbare Stelle, ${stats.geschützt} sauber abgelehnt`
        + (office ? `, LibreOffice: ${stats.officeOk}/${stats.office} bestätigt` : ''))
}

const byStep = {}
for (const problem of report.problems) (byStep[problem.ext + ' / ' + problem.step] ||= []).push(problem)
for (const [key, list] of Object.entries(byStep)) {
    console.log(`\n── ${key}: ${list.length}`)
    for (const problem of list.slice(0, 8)) console.log('   ' + problem.path + '\n      ' + problem.message)
}
if (report.office.length) {
    console.log('\n── LibreOffice zeigt die Änderung nicht:')
    for (const entry of report.office.slice(0, 20)) console.log('   ' + entry.path + ' — ' + entry.result)
}
if (reportFile) writeFileSync(reportFile, JSON.stringify(report, null, 2))
process.exit(report.problems.length ? 1 : 0)
