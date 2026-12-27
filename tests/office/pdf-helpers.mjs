// tests/office/pdf-helpers.mjs
//
// Helfer für die PDF-Tests: Testdateien laden, Varianten (gedreht, CropBox mit
// Versatz) in-memory herstellen und das Ergebnis von echten Programmen
// (pdftotext, pdftoppm, pdfinfo, mutool, Ghostscript) gegenlesen lassen.

import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { PDFDocument, degrees } from 'pdf-lib'

export const PDF_FIXTURES = join(dirname(fileURLToPath(import.meta.url)), 'fixtures', 'pdf')

export const pdfFixture = (name) => new Uint8Array(readFileSync(join(PDF_FIXTURES, name)))

/** Kopie der Datei mit anderer Drehung und/oder CropBox (alle Seiten) */
export async function variant(bytes, { rotate = 0, crop = null, mediaOffset = null } = {}) {
    const doc = await PDFDocument.load(bytes, { updateMetadata: false })
    for (const page of doc.getPages()) {
        if (mediaOffset) page.setMediaBox(mediaOffset.x, mediaOffset.y, mediaOffset.width, mediaOffset.height)
        if (rotate) page.setRotation(degrees(rotate))
        if (crop) page.setCropBox(crop.x, crop.y, crop.width, crop.height)
    }
    return new Uint8Array(await doc.save())
}

/** Datei in einem Wegwerfordner ablegen und `fn(pfad, ordner)` ausführen */
export function withFile(bytes, fn, name = 'a.pdf') {
    const dir = mkdtempSync(join(tmpdir(), 'oserp-pdf-test-'))
    try {
        const path = join(dir, name)
        writeFileSync(path, bytes)
        return fn(path, dir)
    } finally {
        rmSync(dir, { recursive: true, force: true })
    }
}

const run = (cmd, args) => execFileSync(cmd, args, { stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 256 * 1024 * 1024 })

/** Text einer Seite (1-basiert) oder des ganzen Dokuments, wie pdftotext ihn liest */
export function pdfText(bytes, page = 0) {
    return withFile(bytes, (path) => {
        const args = page ? ['-f', String(page), '-l', String(page), path, '-'] : [path, '-']
        return run('pdftotext', args).toString('utf8')
    })
}

/** Text je Seite */
export function pdfPageTexts(bytes, count) {
    return Array.from({ length: count }, (_, i) => pdfText(bytes, i + 1).trim())
}

/** pdfinfo als Objekt (Schlüssel → Wert); wirft, wenn die Datei nicht lesbar ist */
export function pdfInfo(bytes, page = 0) {
    return withFile(bytes, (path) => {
        const args = page ? ['-f', String(page), '-l', String(page), path] : [path]
        const out = run('pdfinfo', args).toString('utf8')
        const info = {}
        for (const line of out.split('\n')) {
            const i = line.indexOf(':')
            if (i > 0) info[line.slice(0, i).trim()] = line.slice(i + 1).trim()
        }
        return info
    })
}

/**
 * Seite mit 72 dpi (1 Pixel = 1 pt) rastern.
 *
 * @returns {{ width: number, height: number, data: Uint8Array, at(x: number, y: number): number[] }}
 */
export function renderPage(bytes, page = 1, dpi = 72) {
    return withFile(bytes, (path) => {
        const ppm = run('pdftoppm', ['-cropbox', '-r', String(dpi), '-f', String(page), '-l', String(page), '-singlefile', path])
        // P6\n<w> <h>\n255\n<Daten>
        let pos = 0
        const token = () => {
            while (ppm[pos] === 0x20 || ppm[pos] === 0x0a || ppm[pos] === 0x0d) pos++
            let s = ''
            while (ppm[pos] !== 0x20 && ppm[pos] !== 0x0a && ppm[pos] !== 0x0d) s += String.fromCharCode(ppm[pos++])
            return s
        }
        token() // P6
        const width = Number(token())
        const height = Number(token())
        token() // 255
        pos++
        const data = new Uint8Array(ppm.subarray(pos))
        return { width, height, data, at: (x, y) => Array.from(data.subarray((y * width + x) * 3, (y * width + x) * 3 + 3)) }
    })
}

/** Umschließendes Rechteck aller Pixel, die in b anders sind als in a (gleiche Größe) — null, wenn gleich */
export function diffBox(a, b) {
    if (a.width !== b.width || a.height !== b.height) throw new Error(`Größen verschieden: ${a.width}x${a.height} gegen ${b.width}x${b.height}`)
    let x0 = Infinity
    let y0 = Infinity
    let x1 = -1
    let y1 = -1
    for (let y = 0; y < a.height; y++) {
        for (let x = 0; x < a.width; x++) {
            const i = (y * a.width + x) * 3
            if (a.data[i] !== b.data[i] || a.data[i + 1] !== b.data[i + 1] || a.data[i + 2] !== b.data[i + 2]) {
                if (x < x0) x0 = x
                if (x > x1) x1 = x
                if (y < y0) y0 = y
                if (y > y1) y1 = y
            }
        }
    }
    return x1 < 0 ? null : { x0, y0, x1, y1 }
}

/** Prüft mit Ghostscript und mutool, dass die Datei fehlerfrei lesbar ist; liefert Fehlertext oder '' */
export function validationErrors(bytes) {
    return withFile(bytes, (path) => {
        const errors = []
        try {
            const gs = execFileSync('gs', ['-q', '-dNODISPLAY', '-dNOPAUSE', '-dBATCH', '-dNOSAFER', path], { stdio: ['ignore', 'pipe', 'pipe'] })
            void gs
        } catch (e) {
            errors.push('gs: ' + String(e.stderr || e.stdout || e.message).slice(0, 300))
        }
        try {
            run('mutool', ['info', path])
        } catch (e) {
            errors.push('mutool: ' + String(e.stderr || e.message).slice(0, 300))
        }
        try {
            run('pdfinfo', [path])
        } catch (e) {
            errors.push('pdfinfo: ' + String(e.stderr || e.message).slice(0, 300))
        }
        return errors.join('\n')
    })
}

/** Alle Zeichenketten der Datei im Klartext (mutool clean -d entpackt die Ströme) */
export function decompressed(bytes) {
    return withFile(bytes, (path, dir) => {
        const out = join(dir, 'd.pdf')
        run('mutool', ['clean', '-d', '-a', path, out])
        return readFileSync(out).toString('latin1')
    })
}

/** Gliederung (Lesezeichen) als Titelliste */
export function outlineTitles(bytes) {
    return withFile(bytes, (path) => {
        try {
            return run('mutool', ['show', path, 'outline']).toString('utf8').split('\n').map((l) => (l.match(/"([^"]*)"/) || [])[1]).filter(Boolean)
        } catch {
            return []
        }
    })
}

/** Gleiche Bytes? */
export const sameBytes = (a, b) => a.length === b.length && a.every((v, i) => v === b[i])
