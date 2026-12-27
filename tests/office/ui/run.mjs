// tests/office/ui/run.mjs
//
// Oberflächentest der eingebauten Editoren des Dateimanagers: ein echter
// Browser (Chrome, ohne Fenster) öffnet jede Datei eines Ordners im
// Editor-Rahmen, bedient ihn mit Maus und Tastatur, speichert — und das
// Ergebnis wird mit den Bibliotheken und mit LibreOffice gegengeprüft.
//
//   node tests/office/ui/run.mjs <Ordner mit Testdateien> [--aus <Ordner>] [--fotos <Ordner>] [--nur <Teil des Namens>]
//
// Die Dateien des Ordners werden nicht angefasst: der Test arbeitet auf Kopien
// im Speicher. Mit --aus landen die gespeicherten Ergebnisse in einem Ordner
// (zum Nachsehen in LibreOffice oder Word), mit --fotos Bildschirmfotos.
//
// Den Server ersetzt eine kleine Nachbildung der Speicher-Schnittstelle
// (backend/api/customer_vendor/editor.php): laden, speichern mit Prüfung des
// Ausgangsstands, Versionen. Anmeldung und Rechte prüft der echte Server —
// die sind hier nicht Gegenstand.
//
// Braucht Chrome (/usr/bin/google-chrome oder CHROME_PATH) und Puppeteer aus
// backend/portal-runner.

import http from 'node:http'
import { createHash } from 'node:crypto'
import { readdirSync, readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs'
import { join, dirname, extname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'
import { createServer } from 'vite'
import { SCENARIOS, kindOf } from './szenarien.mjs'

const here = dirname(fileURLToPath(import.meta.url))
const root = resolve(here, '../../..')
const require = createRequire(join(root, 'backend/portal-runner/package.json'))
const puppeteer = require('puppeteer-core')

const args = process.argv.slice(2)
const option = (name) => {
    const at = args.indexOf('--' + name)
    if (at < 0) return null
    return args.splice(at, 2)[1]
}
const outDir = option('aus')
const shotDir = option('fotos')
const only = option('nur')
const inputDir = args[0]
if (!inputDir) {
    console.error('Aufruf: node tests/office/ui/run.mjs <Ordner mit Testdateien> [--aus <Ordner>] [--fotos <Ordner>] [--nur <Name>]')
    process.exit(2)
}
for (const dir of [outDir, shotDir]) if (dir) mkdirSync(dir, { recursive: true })

const sha1 = (bytes) => createHash('sha1').update(bytes).digest('hex')

// ───────────────────── Nachbildung der Speicher-Schnittstelle ─────────────────────

/** Name → { bytes, versions: [{ id, time, user, size, bytes }], saves: Zahl } */
const store = new Map()
for (const name of readdirSync(inputDir).sort()) {
    const ext = extname(name).slice(1).toLowerCase()
    if (!kindOf(ext) || name.startsWith('.')) continue
    if (only && !name.toLowerCase().includes(only.toLowerCase())) continue
    store.set(name, { bytes: readFileSync(join(inputDir, name)), versions: [], saves: 0 })
}

const nameOf = (path) => String(path || '').replace(/^local:\/\//, '').split('/').pop()
const reply = (res, body, status = 200) => {
    res.writeHead(status, { 'Content-Type': 'application/json' })
    res.end(JSON.stringify(body))
}
const ok = (payload) => ({ success: true, text: '', payload })
const fail = (code, message) => ({ success: false, text: code, payload: message })

const api = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://localhost')
    const chunks = []
    for await (const chunk of req) chunks.push(chunk)
    const body = Buffer.concat(chunks)

    if (req.method === 'GET') {
        const entry = store.get(nameOf(url.searchParams.get('path')))
        if (url.searchParams.get('action') !== 'vfDownload' || !entry) return reply(res, fail('NOT_FOUND', 'Datei nicht gefunden'), 404)
        res.writeHead(200, { 'Content-Type': 'application/octet-stream' })
        return res.end(entry.bytes)
    }

    const type = req.headers['content-type'] || ''
    if (type.startsWith('multipart/form-data')) {
        const form = await new Request('http://localhost/', { method: 'POST', headers: { 'content-type': type }, body }).formData()
        const entry = store.get(nameOf(form.get('path')))
        if (form.get('action') !== 'editorSave' || !entry) return reply(res, fail('NOT_FOUND', 'Datei nicht gefunden'))
        const upload = Buffer.from(await form.get('file').arrayBuffer())
        if (form.get('as_ext')) {
            // Format gewechselt: Kopie neben dem Original
            const name = nameOf(form.get('path')).replace(/\.[^.]+$/, '') + '.' + form.get('as_ext')
            store.set(name, { bytes: upload, versions: [], saves: 1, copyOf: nameOf(form.get('path')) })
            return reply(res, ok({ name, hash: sha1(upload), size: upload.length, path: 'test/' + name, copy: true, version_kept: false }))
        }
        const base = String(form.get('base_hash') || '').toLowerCase()
        if (base && !form.get('force') && base !== sha1(entry.bytes)) return reply(res, fail('EDITOR_CONFLICT', 'Die Datei wurde inzwischen von jemand anderem geändert'))
        entry.versions.unshift({ id: String(entry.versions.length + 1), time: new Date().toISOString(), user: 'test', size: entry.bytes.length, bytes: entry.bytes })
        entry.bytes = upload
        entry.saves++
        return reply(res, ok({ name: nameOf(form.get('path')), hash: sha1(upload), size: upload.length, path: form.get('path'), copy: false, version_kept: true, versions: entry.versions.length }))
    }

    let data = {}
    try { data = JSON.parse(body.toString('utf8') || '{}') } catch { /* leer */ }
    if (data.action === 'editorVersions') {
        const entry = store.get(nameOf(data.path))
        return reply(res, ok({ versions: (entry?.versions || []).map(({ bytes, ...rest }) => rest), keep: 20 }))
    }
    if (data.action === 'officeInfo') return reply(res, ok({ enabled: false, extensions: {}, new_types: [], new_extensions: [], builtin_first: true }))
    return reply(res, fail('UNKNOWN_ACTION', 'Im Test nicht nachgebildet: ' + data.action))
})
await new Promise((done) => api.listen(0, '127.0.0.1', done))
const apiUrl = 'http://127.0.0.1:' + api.address().port

// ───────────────────────────── Seite und Browser ─────────────────────────────

const vite = await createServer({
    root,
    configFile: join(root, 'vite.config.js'),
    logLevel: 'error',
    clearScreen: false,
    server: { host: '127.0.0.1', port: 5199, strictPort: false, open: false, proxy: { '/api': { target: apiUrl, changeOrigin: true } } },
})
await vite.listen()
const pageUrl = `http://127.0.0.1:${vite.config.server.port}/tests/office/ui/index.html`

const chrome = process.env.CHROME_PATH || ['/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser'].find(existsSync)
const browser = await puppeteer.launch({
    executablePath: chrome,
    headless: true,
    args: ['--no-sandbox', '--disable-dev-shm-usage', '--lang=de-DE'],
})

/**
 * Dateien, die sich nicht bearbeiten lassen (Name beginnt mit „Kaputt“ oder
 * „Verschlüsselt“): der Editor muss das in einem verständlichen Satz sagen,
 * statt abzustürzen oder leer zu bleiben.
 */
async function refusal(ctx) {
    await ctx.page.waitForFunction(() => !!document.querySelector('.file-editor__state p'), { timeout: 60000 })
    const text = await ctx.page.evaluate(() => document.querySelector('.file-editor__state p').innerText.trim())
    if (!/\s/.test(text) || text.startsWith('FileEditor.') || text.length < 20) throw new Error('keine verständliche Meldung: ' + text)
    ctx.step('sauber abgelehnt: „' + text + '“')
    await ctx.shot('abgelehnt')
}

const results = []
let failures = 0
try {
    const page = await browser.newPage()
    await page.setViewport({ width: 1440, height: 900 })
    const problems = []
    page.on('pageerror', (error) => problems.push('Fehler in der Seite: ' + error.message))
    page.on('console', (message) => {
        if (message.type() !== 'error') return
        const text = message.text()
        // Der Entwicklungsserver meldet fehlende Nebensächlichkeiten (Favicon, Devtools): kein Befund
        if (/favicon|__devtools|Failed to load resource/.test(text)) return
        problems.push('Konsole: ' + text)
    })
    // „Seite verlassen? Ungespeicherte Änderungen …“ beim Neuladen zwischen zwei Dateien: bestätigen
    page.on('dialog', (dialog) => { dialog.accept().catch(() => {}) })
    await page.goto(pageUrl, { waitUntil: 'domcontentloaded' })
    // Der erste Aufruf baut die Abhängigkeiten vor und lädt die Seite dabei mitunter neu
    await page.waitForFunction('window.__ready === true', { timeout: 180000 })

    // Der Entwicklungsserver baut beim ersten Öffnen jeder Editor-Art deren Pakete vor und lädt die
    // Seite dabei neu. Darum jede Art einmal vorab öffnen, bevor die eigentliche Prüfung beginnt.
    const reload = async () => {
        for (let attempt = 0; ; attempt++) {
            try {
                await page.goto(pageUrl, { waitUntil: 'domcontentloaded', timeout: 60000 })
                await page.waitForFunction('window.__ready === true', { timeout: 60000 })
                return
            } catch (error) {
                if (attempt >= 2) throw error
            }
        }
    }
    const warmed = new Set()
    for (const [name] of store) {
        const kind = kindOf(extname(name).slice(1).toLowerCase())
        if (warmed.has(kind)) continue
        warmed.add(kind)
        await page.evaluate((path) => { window.__open(path) }, 'local://test/' + name).catch(() => {})
        await new Promise((done) => setTimeout(done, 6000))
        await reload()
    }

    for (const [name, entry] of store) {
        if (entry.copyOf) continue
        const ext = extname(name).slice(1).toLowerCase()
        const kind = kindOf(ext)
        const result = { name, kind, steps: [], ok: true }
        const original = entry.bytes
        problems.length = 0
        const ctx = {
            page, name, ext, original, root,
            /** Schritt festhalten */
            step: (text) => result.steps.push(text),
            /** Aktueller Stand auf dem „Server“ */
            saved: () => store.get(name).bytes,
            saves: () => store.get(name).saves,
            /** Kopie in anderem Format (z.B. BMP → PNG), falls der Editor eine anlegt */
            copy: () => [...store.entries()].find(([, value]) => value.copyOf === name) || null,
            shot: async (label) => {
                if (shotDir) await page.screenshot({ path: join(shotDir, `${name}.${label}.png`) })
            },
        }
        const started = Date.now()
        try {
            await page.evaluate((path) => { window.__open(path) }, 'local://test/' + name)
            if (/^(kaputt|verschl)/i.test(name)) await refusal(ctx)
            else await SCENARIOS[kind](ctx)
            if (problems.length) throw new Error(problems.join(' | '))
        } catch (error) {
            result.ok = false
            result.error = error.message
            failures++
            await ctx.shot('fehler').catch(() => {})
        }
        result.ms = Date.now() - started
        results.push(result)
        if (outDir && store.get(name).saves) writeFileSync(join(outDir, name), store.get(name).bytes)
        const copy = ctx.copy()
        if (outDir && copy) writeFileSync(join(outDir, copy[0]), copy[1].bytes)
        console.log(`${result.ok ? '✔' : '✖'} ${name} (${kind}, ${result.ms} ms)`)
        for (const step of result.steps) console.log('    ' + step)
        if (!result.ok) console.log('    FEHLER: ' + result.error)
        // Zurück zum leeren Rahmen: Seite neu laden (schließt jeden offenen Dialog sicher)
        await reload()
    }
} finally {
    await browser.close()
    await vite.close()
    api.close()
}

console.log(`\n${results.length} Dateien, ${results.length - failures} in Ordnung, ${failures} mit Fehler`)
process.exit(failures ? 1 : 0)
