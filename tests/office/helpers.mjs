// tests/office/helpers.mjs
//
// Gemeinsame Helfer für die Tests der eingebauten Editoren (node --test).
// Die Tests arbeiten mit echten Dateien aus Microsoft Office und LibreOffice
// (tests/office/fixtures/, Herkunft: fixtures/README.md) und lassen gespeicherte
// Ergebnisse von einem echten LibreOffice gegenlesen.

import { readFileSync, readdirSync, writeFileSync, mkdtempSync, rmSync, existsSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import { join, dirname, basename, extname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { openPackage } from '../../src/core/lib/office/package.js'
import { parseXml, serializeXml } from '../../src/core/lib/office/xml.js'

export const FIXTURES = join(dirname(fileURLToPath(import.meta.url)), 'fixtures')

/** Datei als Uint8Array */
export function load(path) {
    return new Uint8Array(readFileSync(path))
}

/**
 * Alle Testdateien mit dieser Endung, quer über die Unterordner.
 *
 * @param {string} ext z.B. 'docx'
 * @returns {{ name: string, path: string, source: string }[]}
 */
export function fixtures(ext) {
    const out = []
    for (const source of readdirSync(FIXTURES, { withFileTypes: true })) {
        if (!source.isDirectory()) continue
        for (const name of readdirSync(join(FIXTURES, source.name)).sort()) {
            if (extname(name).toLowerCase() === '.' + ext) {
                out.push({ name, path: join(FIXTURES, source.name, name), source: source.name })
            }
        }
    }
    return out
}

/** Eine bestimmte Testdatei, z.B. fixture('poi/SampleDoc.docx') */
export function fixture(relPath) {
    return load(join(FIXTURES, relPath))
}

/** Gleichwertiges XML? (gleich nach einheitlichem Neuschreiben beider Seiten) */
export function xmlEquivalent(a, b) {
    const norm = (text) => serializeXml(parseXml(text)).replace(/^<\?xml[^?]*\?>\s*/, '')
    return norm(a) === norm(b)
}

/**
 * Zwei Pakete Teil für Teil vergleichen.
 *
 * @returns {{ identical: string[], equivalent: string[], different: string[], added: string[], removed: string[] }}
 *   identical = Byte für Byte gleich, equivalent = als XML gleichwertig, different = inhaltlich anders
 */
export function compareParts(bytesBefore, bytesAfter) {
    const before = openPackage(bytesBefore)
    const after = openPackage(bytesAfter)
    const result = { identical: [], equivalent: [], different: [], added: [], removed: [] }
    for (const name of before.names()) {
        if (!after.has(name)) { result.removed.push(name); continue }
        const a = before.read(name)
        const b = after.read(name)
        if (a.length === b.length && a.every((value, i) => value === b[i])) { result.identical.push(name); continue }
        let same = false
        if (/\.(xml|rels|vml)$/i.test(name)) {
            try { same = xmlEquivalent(before.readText(name), after.readText(name)) } catch { same = false }
        }
        result[same ? 'equivalent' : 'different'].push(name)
    }
    for (const name of after.names()) if (!before.has(name)) result.added.push(name)
    return result
}

let libreOffice
/** Ist ein LibreOffice zum Gegenlesen da? (Sonst überspringen die Tests diesen Teil.) */
export function hasLibreOffice() {
    if (libreOffice === undefined) {
        try {
            execFileSync('soffice', ['--version'], { stdio: 'pipe', timeout: 30000 })
            libreOffice = true
        } catch {
            libreOffice = false
        }
    }
    return libreOffice
}

/**
 * Datei von LibreOffice öffnen und in ein anderes Format wandeln lassen — der
 * Nachweis, dass eine echte Office-Anwendung das Gespeicherte lesen kann.
 *
 * @param {Uint8Array} bytes  Inhalt der Datei
 * @param {string} ext        ihre Endung, z.B. 'docx'
 * @param {string} target     Zielformat für --convert-to, z.B. 'txt:Text (encoded):UTF8', 'csv', 'pdf'
 * @returns {Buffer} Inhalt der gewandelten Datei
 */
export function libreOfficeConvert(bytes, ext, target) {
    const dir = mkdtempSync(join(tmpdir(), 'oserp-office-test-'))
    try {
        const input = join(dir, 'eingabe.' + ext)
        writeFileSync(input, bytes)
        // Eigenes Profil je Aufruf: mehrere Tests dürfen gleichzeitig laufen
        execFileSync('soffice', [
            '-env:UserInstallation=file://' + join(dir, 'profil'),
            '--headless', '--convert-to', target, '--outdir', join(dir, 'aus'), input,
        ], { stdio: 'pipe', timeout: 180000 })
        const outExt = target.split(':')[0]
        const output = join(dir, 'aus', 'eingabe.' + outExt)
        if (!existsSync(output)) throw new Error('LibreOffice konnte die Datei nicht öffnen (' + basename(input) + ' → ' + outExt + ')')
        return readFileSync(output)
    } finally {
        rmSync(dir, { recursive: true, force: true })
    }
}

/** Text einer Text- oder Präsentationsdatei, wie LibreOffice ihn liest */
export function libreOfficeText(bytes, ext) {
    const viaPdf = ['pptx', 'odp'].includes(ext)
    if (!viaPdf) return libreOfficeConvert(bytes, ext, 'txt:Text (encoded):UTF8').toString('utf8')
    // Präsentationen kennen keinen Textexport: über PDF und pdftotext
    const pdf = libreOfficeConvert(bytes, ext, 'pdf')
    const dir = mkdtempSync(join(tmpdir(), 'oserp-office-test-'))
    try {
        writeFileSync(join(dir, 'a.pdf'), pdf)
        return execFileSync('pdftotext', ['-layout', join(dir, 'a.pdf'), '-'], { stdio: 'pipe' }).toString('utf8')
    } finally {
        rmSync(dir, { recursive: true, force: true })
    }
}
