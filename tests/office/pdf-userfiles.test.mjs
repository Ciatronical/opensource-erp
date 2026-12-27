// tests/office/pdf-userfiles.test.mjs
//
// Stichprobe an echten, privaten PDF des Benutzers (nur gelesen, nie kopiert):
// laden → markieren → speichern → wieder laden. Läuft nur, wenn das Verzeichnis
// existiert (z. B. auf dem Entwicklungsrechner); sonst übersprungen. Wer andere
// PDF prüfen will: Umgebungsvariable OSERP_PDF_SAMPLE_DIR setzen.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs'
import { join, extname } from 'node:path'
import { inspectPdf, PdfError } from '../../src/core/lib/pdf/inspect.js'
import { applyOps } from '../../src/core/lib/pdf/write.js'
import { pdfText, pdfInfo, validationErrors } from './pdf-helpers.mjs'

const DIR = process.env.OSERP_PDF_SAMPLE_DIR || '/home/work/autoprofis'
const SAMPLE = Number(process.env.OSERP_PDF_SAMPLE_SIZE || 60)
const MAX_BYTES = 25 * 1024 * 1024

function findPdfs(dir, out = [], depth = 0) {
    if (depth > 6) return out
    let entries
    try {
        entries = readdirSync(dir, { withFileTypes: true })
    } catch {
        return out
    }
    for (const e of entries.sort((a, b) => a.name.localeCompare(b.name))) {
        const path = join(dir, e.name)
        if (e.isDirectory()) findPdfs(path, out, depth + 1)
        else if (e.isFile() && extname(e.name).toLowerCase() === '.pdf') out.push(path)
    }
    return out
}

test('Stichprobe echter PDF: laden, markieren, speichern, wieder laden', { skip: !existsSync(DIR) && 'Verzeichnis fehlt', timeout: 900000 }, async () => {
    const all = findPdfs(DIR).filter((p) => statSync(p).size <= MAX_BYTES)
    const step = Math.max(1, Math.floor(all.length / SAMPLE))
    const sample = all.filter((_, i) => i % step === 0).slice(0, SAMPLE)
    const stats = { found: all.length, tested: sample.length, ok: 0, encrypted: 0, invalid: 0, failedRoundtrip: [], warnings: {}, pagesTotal: 0, deletedChecks: 0 }

    for (const path of sample) {
        const bytes = new Uint8Array(readFileSync(path))
        let info
        try {
            info = await inspectPdf(bytes)
        } catch (e) {
            assert.ok(e instanceof PdfError, 'nur PdfError: ' + path)
            stats[e.code]++
            continue
        }
        for (const w of info.warnings) stats.warnings[w.code] = (stats.warnings[w.code] || 0) + 1
        const n = info.pageCount
        stats.pagesTotal += n
        const box = info.pages[0].box
        try {
            // Nur Zeichnungen (kein Text): Der Text des Dokuments darf sich nicht ändern
            const ops = [
                { type: 'cover', page: 0, a: { x: 10, y: 10 }, b: { x: box.width / 3, y: box.height / 6 }, color: '#ffffff' },
                { type: 'draw', page: 0, shape: 'pen', color: '#e53935', width: 3, a: { x: 20, y: 20 }, b: { x: 80, y: 80 }, points: [{ x: 20, y: 20 }, { x: 50, y: 70 }, { x: 80, y: 30 }] },
                { type: 'draw', page: n - 1, shape: 'arrow', color: '#e53935', width: 4, a: { x: 30, y: 30 }, b: { x: 120, y: 90 } },
                { type: 'draw', page: n - 1, shape: 'ellipse', color: '#fdd835', width: 4, a: { x: 40, y: 40 }, b: { x: 140, y: 100 } },
            ]
            const r = await applyOps(bytes, ops)
            assert.equal(r.pages, n)
            const again = await inspectPdf(r.bytes)
            assert.equal(again.pageCount, n, 'Seitenzahl')
            assert.equal(pdfText(r.bytes), pdfText(bytes), 'Text unverändert')
            assert.equal(validationErrors(r.bytes), '', 'lesbar')
            const a = pdfInfo(bytes)
            const b = pdfInfo(r.bytes)
            for (const k of ['Title', 'Author', 'Subject', 'Keywords', 'Creator', 'CreationDate']) assert.equal(b[k], a[k], 'Metadaten ' + k)
            // Drehen der letzten Seite (pdftotext liest gedrehte Seiten in anderer Reihenfolge — deshalb getrennt geprüft)
            const rot = await applyOps(bytes, [{ type: 'rotate', page: n - 1, delta: 90 }])
            const before = Number(Object.entries(pdfInfo(bytes, n)).find(([k]) => new RegExp(`^Page\\s+${n} rot$`).test(k))[1])
            const after = Number(Object.entries(pdfInfo(rot.bytes, n)).find(([k]) => new RegExp(`^Page\\s+${n} rot$`).test(k))[1])
            assert.equal(after, (before + 90) % 360, 'Drehung')
            // Seiten löschen/umsortieren (ab 3 Seiten): Seitenzahl und Text der verbleibenden Seiten
            if (n >= 3) {
                const r2 = await applyOps(bytes, [{ type: 'delete', page: 1 }, { type: 'move', page: n - 1, dir: -1 }])
                assert.equal((await inspectPdf(r2.bytes)).pageCount, n - 1)
                // Bei genau 3 Seiten rückt die letzte Seite nach dem Löschen der zweiten an die erste Stelle
                const expectedFirst = pdfText(bytes, n === 3 ? 3 : 1).trim()
                assert.equal(pdfText(r2.bytes, 1).trim(), expectedFirst, 'erste Seite unverändert')
                stats.deletedChecks++
            }
            stats.ok++
        } catch (e) {
            stats.failedRoundtrip.push(path.replace(DIR, '…') + ': ' + String(e.message).split('\n')[0].slice(0, 160))
        }
    }
    console.log('PDF-Stichprobe: ' + JSON.stringify({ ...stats, failedRoundtrip: stats.failedRoundtrip.length }))
    if (stats.failedRoundtrip.length) console.log('Fehlgeschlagen:\n' + stats.failedRoundtrip.join('\n'))
    assert.deepEqual(stats.failedRoundtrip, [], 'jede ladbare Datei übersteht Markieren und Speichern')
    assert.ok(stats.ok > 0)
})
