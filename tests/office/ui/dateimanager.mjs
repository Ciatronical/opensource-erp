// tests/office/ui/dateimanager.mjs
//
// Oberflächentest des Dateimanagers (Dokumente-Tab): ein echter Browser
// (Chrome, ohne Fenster) prüft die Wege, auf denen Dateien hineinkommen, und
// dass nirgends der Speichername „local://“ zu lesen ist.
//
//   node tests/office/ui/dateimanager.mjs [--fotos <Ordner>]
//
// Geprüft wird:
//   - „Hochladen“ in der Werkzeugleiste öffnet gleich die Dateiauswahl
//     (kein Zwischenfenster), die Datei landet im geöffneten Ordner
//   - dasselbe über das Menü „Datei“ und über die Ablageleiste
//   - Hineinziehen (auch auf einen Ordner) und Einfügen aus der Zwischenablage
//   - in einem Unterordner landet die Datei in diesem Unterordner
//   - Pfadzeile und Verschieben-Fenster zeigen Ordnernamen ohne „local://“
//
// Den Server ersetzt eine Nachbildung der Dateimanager-Schnittstelle
// (backend/api/customer_vendor/filemanager.php) mit einem Ordnerbaum im Speicher.

import http from 'node:http'
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'
import { createServer } from 'vite'

const here = dirname(fileURLToPath(import.meta.url))
const root = resolve(here, '../../..')
const require = createRequire(join(root, 'backend/portal-runner/package.json'))
const puppeteer = require('puppeteer-core')

const args = process.argv.slice(2)
const shotAt = args.indexOf('--fotos')
const shotDir = shotAt >= 0 ? args[shotAt + 1] : null
if (shotDir) mkdirSync(shotDir, { recursive: true })

// ───────────────────── Nachbildung der Dateimanager-Schnittstelle ─────────────────────

const STORAGE = 'local'
/** Ordnerpfad (ohne Speichername) → Map Name → { type, size } */
const tree = new Map([
    ['', new Map([
        ['1&1_Telekom', { type: 'dir' }],
        ['Rechnungen', { type: 'dir' }],
        ['Angebot.pdf', { type: 'file', size: 1200 }],
        ['Notiz.txt', { type: 'file', size: 12 }],
    ])],
    ['1&1_Telekom', new Map([['Vertrag.pdf', { type: 'file', size: 900 }]])],
    ['Rechnungen', new Map()],
])
/** Alle Uploads in der Reihenfolge ihres Eintreffens: { path, name, size } */
const uploads = []
/** Über „Neues Dokument" angelegte Dateien */
const created = []
const unknown = []

const strip = (path) => String(path || '').replace(new RegExp('^' + STORAGE + '://'), '').replace(/^\/+|\/+$/g, '')
const entryOf = (dir, name, item) => ({
    storage: STORAGE,
    dir: STORAGE + '://' + dir,
    basename: name,
    path: STORAGE + '://' + (dir ? dir + '/' + name : name),
    last_modified: 1765700000,
    visibility: 'public',
    type: item.type,
    file_size: item.type === 'dir' ? null : item.size,
    extension: item.type === 'dir' ? '' : (name.split('.').pop() || '').toLowerCase(),
    mime_type: item.type === 'dir' ? null : 'application/octet-stream',
})
const listing = (dir) => {
    const items = [...(tree.get(dir) || new Map()).entries()].map(([name, item]) => entryOf(dir, name, item))
    items.sort((a, b) => (a.type === b.type ? a.basename.localeCompare(b.basename) : a.type === 'dir' ? -1 : 1))
    return { storages: [STORAGE], dirname: STORAGE + '://' + dir, files: items }
}
const reply = (res, body, status = 200) => {
    res.writeHead(status, { 'Content-Type': 'application/json' })
    res.end(JSON.stringify(body))
}
const ok = (payload) => ({ success: true, text: '', payload })
const fail = (code, message) => ({ success: false, text: code, payload: message })

const api = http.createServer(async (req, res) => {
    const chunks = []
    for await (const chunk of req) chunks.push(chunk)
    const body = Buffer.concat(chunks)
    const type = req.headers['content-type'] || ''

    if (type.startsWith('multipart/form-data')) {
        const form = await new Request('http://localhost/', { method: 'POST', headers: { 'content-type': type }, body }).formData()
        if (form.get('action') !== 'vfUpload') return reply(res, fail('UNKNOWN_ACTION', 'Im Test nicht nachgebildet'))
        const dir = strip(form.get('path'))
        const file = form.get('file')
        if (!tree.has(dir)) return reply(res, fail('NOT_FOUND', 'Ordner nicht gefunden: ' + dir))
        tree.get(dir).set(file.name, { type: 'file', size: file.size })
        uploads.push({ path: String(form.get('path') || ''), name: file.name, size: file.size })
        return reply(res, ok(listing(dir)))
    }

    // Der eingebaute Editor holt die Datei per GET (vfDownload)
    const query = new URL(req.url, 'http://localhost').searchParams
    if (req.method === 'GET' && query.get('action') === 'vfDownload') {
        const parts = strip(query.get('path')).split('/')
        const name = parts.pop()
        const item = tree.get(parts.join('/'))?.get(name)
        if (!item?.bytes) { res.writeHead(404); return res.end() }
        res.writeHead(200, { 'Content-Type': 'application/octet-stream' })
        return res.end(item.bytes)
    }

    let data = {}
    try { data = JSON.parse(body.toString('utf8') || '{}') } catch { /* leer */ }
    if (data.action === 'vfIndex') return reply(res, ok(listing(strip(data.path))))
    // Wie der Server mit eingeschaltetem „Freie Dateiformate für neue Dokumente" (office_free_formats)
    if (data.action === 'officeInfo') return reply(res, ok({ enabled: false, extensions: {}, new_types: [], new_extensions: ['odt', 'ods', 'odp'], builtin_first: true }))
    if (data.action === 'editorCreate') {
        // Wie editorCreate im Server: leere Vorlage der Endung unter freiem Namen in den Ordner legen
        const dir = strip(data.path)
        const template = join(root, 'backend/templates-default/office/leer.' + String(data.ext).replace(/[^a-z0-9]/g, ''))
        if (!tree.has(dir) || !existsSync(template)) return reply(res, fail('EDITOR_TYPE_NOT_SUPPORTED', 'Dieser Dateityp kann nicht neu angelegt werden'))
        const bytes = readFileSync(template)
        const name = data.name + '.' + data.ext
        tree.get(dir).set(name, { type: 'file', size: bytes.length, bytes })
        created.push(name)
        return reply(res, ok({ path: (dir ? dir + '/' : '') + name, size: bytes.length }))
    }
    unknown.push(data.action || req.method + ' ' + req.url)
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
    server: { host: '127.0.0.1', port: 5198, strictPort: false, open: false, proxy: { '/api': { target: apiUrl, changeOrigin: true } } },
})
await vite.listen()
const pageUrl = `http://127.0.0.1:${vite.config.server.port}/tests/office/ui/dateimanager.html`

const chrome = process.env.CHROME_PATH || ['/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser'].find(existsSync)
const browser = await puppeteer.launch({
    executablePath: chrome,
    headless: true,
    args: ['--no-sandbox', '--disable-dev-shm-usage', '--lang=de-DE'],
})

// Dateien, die der Test „von der Festplatte“ auswählt
const work = mkdtempSync(join(tmpdir(), 'oserp-fm-'))
const disk = (name, text) => {
    const path = join(work, name)
    writeFileSync(path, text)
    return path
}

const sleep = (ms) => new Promise((done) => setTimeout(done, ms))
const checks = []
let failures = 0

try {
    const page = await browser.newPage()
    await page.setViewport({ width: 1440, height: 900 })
    const problems = []
    page.on('pageerror', (error) => problems.push('Fehler in der Seite: ' + error.message))
    page.on('console', (message) => {
        if (message.type() !== 'error') return
        const text = message.text()
        if (/favicon|__devtools|Failed to load resource/.test(text)) return
        problems.push('Konsole: ' + text)
    })

    const ready = async () => {
        for (let attempt = 0; ; attempt++) {
            try {
                await page.goto(pageUrl, { waitUntil: 'domcontentloaded', timeout: 60000 })
                await page.waitForFunction('window.__ready === true', { timeout: 180000 })
                await page.waitForFunction(() => document.querySelectorAll('.vuefinder [data-key]').length >= 4, { timeout: 60000 })
                return
            } catch (error) {
                if (attempt >= 3) throw error
                await sleep(3000)
            }
        }
    }
    await ready()
    // Der Entwicklungsserver baut beim ersten Aufruf Pakete vor und lädt die Seite neu: abwarten, neu laden
    await sleep(5000)
    await ready()

    const shot = async (label) => {
        if (shotDir) await page.screenshot({ path: join(shotDir, `Dateimanager.${label}.png`) })
    }
    /** Sichtbarer Text der ganzen Seite samt Fenstern des Dateimanagers */
    const visibleText = () => page.evaluate(() => document.body.innerText)
    const noStorageName = async (where) => {
        const text = await visibleText()
        const at = text.indexOf('local://')
        if (at >= 0) throw new Error(`„local://“ steht ${where}: …${text.slice(Math.max(0, at - 40), at + 60).replace(/\s+/g, ' ')}…`)
    }
    const names = () => page.evaluate(() => [...document.querySelectorAll('.vuefinder [data-key]')].map((el) => el.getAttribute('data-key')))
    const waitForEntry = (key) => page.waitForFunction((k) => !!document.querySelector(`.vuefinder [data-key="${CSS.escape(k)}"]`), { timeout: 15000 }, key)
    const modalOpen = () => page.evaluate(() => !!document.querySelector('.vuefinder__modal-layout'))
    /** Auswahlfenster des Betriebssystems abfangen, das `action` öffnet, und Dateien wählen */
    const pick = async (action, files) => {
        const [chooser] = await Promise.all([page.waitForFileChooser({ timeout: 8000 }), action()])
        if (await modalOpen()) throw new Error('Der Dateimanager hat zusätzlich sein Upload-Fenster geöffnet')
        await chooser.accept(files)
    }
    const waitUploads = async (count) => {
        const until = Date.now() + 15000
        while (uploads.length < count) {
            if (Date.now() > until) throw new Error(`Hochladen kam nicht an (${uploads.length} von ${count})`)
            await sleep(100)
        }
    }
    /** Dateien aus dem „Explorer“ auf ein Element ziehen und loslassen */
    const dropOn = (selector, files) => page.evaluate(async (sel, list) => {
        const target = document.querySelector(sel)
        if (!target) throw new Error('Ziel nicht gefunden: ' + sel)
        const transfer = new DataTransfer()
        for (const [name, text] of list) transfer.items.add(new File([text], name, { type: 'text/plain' }))
        const box = target.getBoundingClientRect()
        const init = { bubbles: true, cancelable: true, dataTransfer: transfer, clientX: box.left + box.width / 2, clientY: box.top + box.height / 2 }
        target.dispatchEvent(new DragEvent('dragenter', init))
        target.dispatchEvent(new DragEvent('dragover', init))
        await new Promise((done) => setTimeout(done, 100))
        const hint = document.querySelector('.fm-drop-paste__pill')?.innerText || ''
        target.dispatchEvent(new DragEvent('drop', init))
        return hint
    }, selector, files)

    const check = async (title, run) => {
        problems.length = 0
        const before = unknown.length
        try {
            const note = await run()
            if (problems.length) throw new Error(problems.join(' | '))
            if (unknown.length > before) throw new Error('Unerwarteter Aufruf an den Server: ' + unknown.slice(before).join(', '))
            checks.push({ title, ok: true })
            console.log('✔ ' + title + (note ? ' — ' + note : ''))
        } catch (error) {
            failures++
            checks.push({ title, ok: false, error: error.message })
            console.log('✖ ' + title + '\n    FEHLER: ' + error.message)
            await shot('fehler-' + checks.length).catch(() => {})
            // Offene Fenster des Dateimanagers schließen, damit die nächste Prüfung sauber beginnt
            await page.keyboard.press('Escape').catch(() => {})
        }
    }

    const toolbarUpload = '.vuefinder__toolbar__actions [title="Hochladen"]'

    await check('Hauptordner: Ordner und Dateien stehen in der Liste, nirgends „local://“', async () => {
        const keys = await names()
        for (const want of ['dir:local://1&1_Telekom', 'file:local://Angebot.pdf']) {
            if (!keys.some((key) => key.endsWith(want.slice(want.indexOf(':') + 1)))) throw new Error('fehlt in der Liste: ' + want + ' (' + keys.join(', ') + ')')
        }
        await noStorageName('im Hauptordner')
        const storage = await page.evaluate(() => {
            const el = document.querySelector('.vuefinder__status-bar__storage-container')
            return !!el && el.getClientRects().length > 0
        })
        if (storage) throw new Error('Die Statuszeile zeigt die Speicherauswahl „LOCAL“')
        await shot('1-hauptordner')
    })

    await check('„Hochladen“ in der Werkzeugleiste: gleich die Dateiauswahl, kein Zwischenfenster', async () => {
        if (!(await page.$(toolbarUpload))) throw new Error('Knopf „Hochladen“ nicht gefunden')
        const count = uploads.length
        await pick(() => page.click(toolbarUpload), [disk('Brief.txt', 'Brief')])
        await waitUploads(count + 1)
        const last = uploads.at(-1)
        if (last.name !== 'Brief.txt' || strip(last.path) !== '') throw new Error('falsches Ziel: ' + JSON.stringify(last))
        await page.waitForFunction(() => [...document.querySelectorAll('.vuefinder [data-key]')].some((el) => el.getAttribute('data-key').endsWith('Brief.txt')), { timeout: 15000 })
        if (await modalOpen()) throw new Error('Nach dem Hochladen steht noch ein Fenster offen')
        return 'ein Klick, Datei steht in der Liste'
    })

    await check('Menü „Datei“ → „Hochladen“: gleich die Dateiauswahl, mehrere Dateien auf einmal', async () => {
        const count = uploads.length
        const opened = await page.evaluate(() => {
            const item = document.querySelector('.vuefinder__menubar__item')
            if (!item) return false
            item.click()
            return true
        })
        if (!opened) throw new Error('Menüleiste nicht gefunden')
        await page.waitForFunction(() => [...document.querySelectorAll('.vuefinder__menubar__dropdown__label')].some((el) => el.textContent.trim() === 'Hochladen'), { timeout: 5000 })
        await pick(() => page.evaluate(() => {
            const label = [...document.querySelectorAll('.vuefinder__menubar__dropdown__label')].find((el) => el.textContent.trim() === 'Hochladen')
            label.closest('.vuefinder__menubar__dropdown__item').click()
        }), [disk('Eins.txt', '1'), disk('Zwei.txt', '22')])
        await waitUploads(count + 2)
        const got = uploads.slice(count).map((u) => u.name).sort().join(',')
        if (got !== 'Eins.txt,Zwei.txt') throw new Error('angekommen: ' + got)
        await sleep(300)
        const menuStillOpen = await page.evaluate(() => [...document.querySelectorAll('.vuefinder__menubar__dropdown')].some((el) => el.offsetParent !== null))
        if (menuStillOpen) throw new Error('Das Menü ist nach der Auswahl offen geblieben')
        return 'zwei Dateien in einem Zug'
    })

    await check('Ablageleiste unter der Liste: Klick öffnet die Dateiauswahl', async () => {
        const count = uploads.length
        await pick(() => page.click('[data-fm-paste-area]'), [disk('Leiste.txt', 'Leiste')])
        await waitUploads(count + 1)
        if (uploads.at(-1).name !== 'Leiste.txt') throw new Error('angekommen: ' + uploads.at(-1).name)
    })

    await check('Hineinziehen auf die freie Fläche: Datei landet im geöffneten Ordner', async () => {
        const count = uploads.length
        const hint = await dropOn('.vuefinder__explorer__selector-area', [['Gezogen.txt', 'gezogen']])
        await waitUploads(count + 1)
        const last = uploads.at(-1)
        if (last.name !== 'Gezogen.txt' || strip(last.path) !== '') throw new Error('falsches Ziel: ' + JSON.stringify(last))
        if (!hint) throw new Error('beim Ziehen erschien kein Hinweis')
        return 'Hinweis beim Ziehen: „' + hint.trim() + '“'
    })

    await check('Hineinziehen auf einen Ordner: Datei landet in diesem Ordner', async () => {
        const count = uploads.length
        const hint = await dropOn('.vuefinder [data-key="dir:local://Rechnungen"]', [['In-Ordner.txt', 'x']])
        await waitUploads(count + 1)
        const last = uploads.at(-1)
        if (strip(last.path) !== 'Rechnungen') throw new Error('falsches Ziel: ' + JSON.stringify(last))
        if (hint.includes('local://')) throw new Error('Hinweis nennt den Speichernamen: ' + hint)
        return 'Hinweis beim Ziehen: „' + hint.trim() + '“'
    })

    await check('Einfügen (Strg+V) eines Bildschirmfotos: landet mit sprechendem Namen im Ordner', async () => {
        const count = uploads.length
        await page.evaluate(() => {
            const transfer = new DataTransfer()
            transfer.items.add(new File([new Uint8Array([137, 80, 78, 71])], 'image.png', { type: 'image/png' }))
            document.body.dispatchEvent(new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: transfer }))
        })
        await waitUploads(count + 1)
        const last = uploads.at(-1)
        if (!/^Bildschirmfoto \d{4}-\d{2}-\d{2} \d{2}-\d{2}-\d{2}\.png$/.test(last.name)) throw new Error('Name: ' + last.name)
        return last.name
    })

    await check('Einfügen, während noch hochgeladen wird: nichts geht verloren', async () => {
        const count = uploads.length
        await page.evaluate(() => {
            for (const name of ['Schnell-1.txt', 'Schnell-2.txt', 'Schnell-3.txt']) {
                const transfer = new DataTransfer()
                transfer.items.add(new File([name], name, { type: 'text/plain' }))
                document.body.dispatchEvent(new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: transfer }))
            }
        })
        await waitUploads(count + 3)
        const got = uploads.slice(count).map((u) => u.name).join(',')
        if (got !== 'Schnell-1.txt,Schnell-2.txt,Schnell-3.txt') throw new Error('angekommen: ' + got)
        await page.waitForFunction(() => !document.querySelector('.fm-drop-paste__bar--busy'), { timeout: 10000 })
        return 'drei Einfügungen direkt hintereinander, alle angekommen'
    })

    await check('Unterordner „1&1_Telekom“: Pfadzeile ohne „local://“, Hochladen landet dort', async () => {
        const folder = '.vuefinder [data-key="dir:local://1&1_Telekom"]'
        await page.click(folder, { clickCount: 2 })
        await waitForEntry('file:local://1&1_Telekom/Vertrag.pdf').catch(async () => {
            // Manche Ansichten öffnen erst beim zweiten Doppelklick
            await page.click(folder, { clickCount: 2 })
            await waitForEntry('file:local://1&1_Telekom/Vertrag.pdf')
        })
        await sleep(300)
        await noStorageName('im Unterordner')
        const text = await visibleText()
        if (!text.includes('1&1_Telekom')) throw new Error('Der Ordnername steht nicht in der Pfadzeile')
        await shot('2-unterordner')
        const count = uploads.length
        await pick(() => page.click(toolbarUpload), [disk('Rechnung.txt', 'R')])
        await waitUploads(count + 1)
        const last = uploads.at(-1)
        if (strip(last.path) !== '1&1_Telekom') throw new Error('falsches Ziel: ' + JSON.stringify(last))
        await waitForEntry('file:local://1&1_Telekom/Rechnung.txt')
        return 'Ziel: ' + strip(last.path)
    })

    await check('Fenster „Verschieben“: Zielordner ohne „local://“', async () => {
        await page.click('.vuefinder [data-key="file:local://1&1_Telekom/Vertrag.pdf"]')
        await page.click('.vuefinder [data-key="file:local://1&1_Telekom/Vertrag.pdf"]', { button: 'right' })
        await page.waitForFunction(() => [...document.querySelectorAll('.vuefinder__context-menu__item')].some((el) => /verschieben/i.test(el.textContent)), { timeout: 5000 })
        await shot('3-rechtsklick')
        await page.evaluate(() => {
            const item = [...document.querySelectorAll('.vuefinder__context-menu__item')].find((el) => /verschieben/i.test(el.textContent))
            ;(item.querySelector('.vuefinder__context-menu__action, .vuefinder__context-menu__link') || item).click()
        })
        await page.waitForFunction(() => !!document.querySelector('.vuefinder__modal-layout'), { timeout: 5000 })
        await sleep(600)
        await shot('4-verschieben')
        await noStorageName('im Fenster „Verschieben“')
        const text = await page.evaluate(() => document.querySelector('.vuefinder__modal-layout').innerText)
        if (!text.includes('1&1_Telekom')) throw new Error('Der Zielordner wird nicht genannt: ' + text.replace(/\s+/g, ' ').slice(0, 200))
        // „Durchsuchen“ klappt den Ordnerbaum im Fenster auf: auch dort kein Speichername
        await page.evaluate(() => {
            const button = [...document.querySelectorAll('.vuefinder__modal-layout button, .vuefinder__modal-layout [role="button"], .vuefinder__modal-layout span, .vuefinder__modal-layout div')]
                .find((el) => el.children.length === 0 && el.textContent.trim() === 'Durchsuchen')
            button?.click()
        })
        await sleep(800)
        await shot('5-verschieben-baum')
        await noStorageName('im Ordnerbaum des Fensters „Verschieben“')
        const tree = await page.evaluate(() => document.querySelector('.vuefinder__modal-layout').innerText)
        if (/(^|\s)local(\s|$)/i.test(tree)) throw new Error('Der Ordnerbaum im Fenster nennt den Speicher „local“: ' + tree.replace(/\s+/g, ' ').slice(0, 300))
        await page.keyboard.press('Escape')
        return 'Ziel wird als Ordnername gezeigt'
    })

    await check('Ordnerbaum links: aufklappen, Ordner stehen darin', async () => {
        const toggled = await page.evaluate(() => {
            const el = document.querySelector('.vuefinder__breadcrumb__toggle-tree, [class*="toggle-tree"]')
            if (!el) return false
            el.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))
            return true
        })
        if (!toggled) throw new Error('Schalter für den Ordnerbaum nicht gefunden')
        await sleep(800)
        await shot('6-ordnerbaum')
        await noStorageName('im Ordnerbaum')
        const text = await page.evaluate(() => document.querySelector('.vuefinder__treestorageitem__info')?.innerText || '')
        if (!/hauptordner/i.test(text)) throw new Error('Die Wurzel des Ordnerbaums heißt nicht „Hauptordner“, sondern: ' + text)
        return 'Wurzel heißt „' + text.trim() + '“'
    })

    await check('„Neues Textdokument“ mit freien Dateiformaten: legt eine ODT an und öffnet sie', async () => {
        const labels = await page.evaluate(() => [...document.querySelectorAll('.file-editor > .v-btn')].map((el) => el.innerText.trim()))
        if (labels.length !== 3) throw new Error('Erwartet drei Knöpfe für neue Dokumente, gefunden: ' + labels.join(' | '))
        const clicked = await page.evaluate(() => {
            const button = [...document.querySelectorAll('.file-editor > .v-btn')].find((el) => /textdokument/i.test(el.innerText))
            button?.click()
            return !!button
        })
        if (!clicked) throw new Error('Knopf „Neues Textdokument“ nicht gefunden: ' + labels.join(' | '))
        await page.waitForSelector('.text-editor__page .ProseMirror', { timeout: 20000 })
        const name = await page.evaluate(() => document.querySelector('.file-editor__name')?.innerText.trim() || '')
        await shot('7-neues-textdokument')
        if (!/\.odt$/i.test(name)) throw new Error('Das neue Dokument ist keine ODT: ' + name)
        if (created.length !== 1 || !/\.odt$/.test(created[0])) throw new Error('Angelegt wurde: ' + created.join(', '))
        await page.evaluate(() => document.querySelector('.file-editor__head [title="Schließen"]')?.click())
        await sleep(600)
        await waitForEntry('file:local://1&1_Telekom/' + name).catch(() => waitForEntry('file:local://' + name))
        return 'Knöpfe: ' + labels.join(', ') + ' → angelegt „' + name + '“'
    })

    await check('Meldungen: Erfolg gemeldet, keine Fehlermeldung', async () => {
        const toasts = await page.evaluate(() => window.__toasts())
        const errors = toasts.filter((item) => /error|alert|close-circle/.test(item.icon || ''))
        if (errors.length) throw new Error('Fehlermeldungen: ' + errors.map((item) => item.title + ' ' + item.text).join(' | '))
        return toasts.length + ' Meldungen'
    })
} finally {
    await browser.close()
    await vite.close()
    api.close()
}

console.log(`\n${checks.length} Prüfungen, ${checks.length - failures} in Ordnung, ${failures} mit Fehler · ${uploads.length} Dateien hochgeladen`)
process.exit(failures ? 1 : 0)
