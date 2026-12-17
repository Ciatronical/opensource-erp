#!/usr/bin/env node
// backend/portal-runner/part-search.mjs
//
// Online-Teilesuche: ein Lieferantenportal in Chrome ohne Fenster öffnen,
// anmelden, eine Teilenummer suchen und den Datenverkehr mitschneiden.
// Aufruf durch backend/api/part_search/lib/source.php; Auftrag als JSON über
// stdin (enthält Zugangsdaten, deshalb nie über die Befehlszeile):
//
//   {mode: "learn"|"search", chrome, url, username, password, number, timeout, selectors}
//
// Ausgabe: eine JSON-Zeile {ok, entries, html, url, status, message}.
// Anmeldemaske und Suchfeld werden an ihren Merkmalen erkannt; selectors
// (cookie, login, username, password, submit, search) überschreibt das je Portal.

import puppeteer from 'puppeteer'

const input = await new Promise(resolve => {
    let text = ''
    process.stdin.setEncoding('utf8')
    process.stdin.on('data', chunk => { text += chunk })
    process.stdin.on('end', () => resolve(text))
})
const job = JSON.parse(input)
const selectors = job.selectors || {}
const deadline = Date.now() + (job.timeout || 40) * 1000 - 4000
const learn = job.mode === 'learn'

let browser = null
let finished = false
const entries = []

class StepError extends Error {
    constructor(status, message) { super(message); this.status = status }
}

async function finish(result) {
    if (finished) return
    finished = true
    const line = JSON.stringify({ entries, ...result }) + '\n'
    await new Promise(resolve => process.stdout.write(line, resolve))
    try { await browser?.close() } catch { /* schon zu */ }
    process.exit(0)
}
process.on('SIGTERM', async () => { try { await browser?.close() } catch { /* schon zu */ } process.exit(1) })
process.on('unhandledRejection', () => { /* verwaiste Navigationen beim Schließen */ })

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
const remaining = () => Math.max(500, deadline - Date.now())

/** Adressen im eigenen Netz ruft der Server für ein fremdes Portal nicht ab */
function isPrivate(address) {
    const host = new URL(address).hostname.replace(/^\[|\]$/g, '')
    // Testaufbau: nur der eigene Rechner, nie das übrige Netz
    if (process.env.OSERP_PART_SEARCH_ALLOW_LOOPBACK === '1' && host === '127.0.0.1') return false
    return /^(localhost|.*\.local|.*\.internal|0\.|10\.|127\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.|::1?$|f[cd][0-9a-f]{2}:|fe80:)/i.test(host)
}

/** Sucht in allen Rahmen das erste sichtbare Element, das die Bewertung am höchsten einstuft */
async function findField(page, kind) {
    let best = null
    for (const frame of page.frames()) {
        let found
        try {
            found = await frame.evaluateHandle((kind, custom) => {
                const visible = el => {
                    const r = el.getBoundingClientRect()
                    const s = getComputedStyle(el)
                    return r.width > 4 && r.height > 4 && s.visibility !== 'hidden' && s.display !== 'none' && !el.disabled && !el.readOnly
                }
                if (custom) return [...document.querySelectorAll(custom)].find(visible) || null
                const label = el => [el.name, el.id, el.placeholder, el.getAttribute('aria-label'), el.title, el.className, el.autocomplete,
                    el.labels?.[0]?.textContent].join(' ').toLowerCase()
                const inputs = [...document.querySelectorAll('input, textarea')].filter(visible)
                const texts = inputs.filter(el => ['text', 'search', 'email', 'tel', 'number', ''].includes((el.getAttribute('type') || '').toLowerCase()))
                const password = inputs.find(el => el.type === 'password')
                if (kind === 'password') return password || null
                if (kind === 'username') {
                    if (!password) return texts.find(el => /user|login|mail|benutzer|kunde|klient/.test(label(el))) || null
                    const before = texts.filter(el => el.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING)
                    return before.reverse().find(el => /user|login|mail|benutzer|kunde|klient|name|nr/.test(label(el))) || before[0] || null
                }
                // Suchfeld: Wortlaut zählt, Filter und Fahrzeugfelder stören
                const score = el => {
                    const text = label(el)
                    let points = 0
                    if (el.type === 'search') points += 4
                    if (/search|such|szukaj|wyszuk|find|query|phrase|fraz/.test(text)) points += 5
                    if (/teil|artikel|article|part|numer|nummer|index|indeks|kod|code|oe\b/.test(text)) points += 4
                    if (/vin|fahrgestell|rejestr|kennzeichen|plate|hsn|tsn|kba|menge|qty|ilo|filter|newsletter|mail|datum|date/.test(text)) points -= 6
                    if (el.getBoundingClientRect().width > 200) points += 1
                    return points
                }
                return texts.map(el => [score(el), el]).filter(x => x[0] > 2).sort((a, b) => b[0] - a[0])[0]?.[1] || null
            }, kind, selectors[kind] || '')
        } catch { continue }
        const element = found.asElement()
        if (element) { best = { element, frame }; break }
    }
    return best
}

/** Schliesst Hinweise zu Cookies — bevorzugt mit „nur notwendige“ */
async function dismissCookies(page) {
    for (const frame of page.frames()) {
        try {
            await frame.evaluate(custom => {
                const own = custom && document.querySelector(custom)
                if (own) { own.click(); return }
                const buttons = [...document.querySelectorAll('button, a[role=button], input[type=button], input[type=submit], .btn')]
                    .filter(b => b.getBoundingClientRect().width > 0 && (b.innerText || b.value || '').trim().length < 60)
                const match = pattern => buttons.find(b => pattern.test((b.innerText || b.value || '').trim()))
                const inNotice = b => b && b.closest('[class*=cookie i], [id*=cookie i], [class*=consent i], [id*=consent i], [class*=gdpr i], [id*=onetrust i], [id*=cybot i], dialog, [role=dialog]')
                const pick = [/nur (notwendige|erforderliche|essenzielle)|ablehnen|reject all|only necessary|necessary only|odrzu|tylko niezb/i,
                    /^(alle )?(akzeptieren|zustimmen)|accept|agree|akceptuj|zgadzam|^ok$/i].map(match).find(inNotice)
                pick?.click()
            }, selectors.cookie || '')
        } catch { /* Rahmen ist weg */ }
    }
}

/** Wartet, bis die Seite ruhig ist, höchstens ms */
async function settle(page, ms = 8000) {
    try { await page.waitForNetworkIdle({ idleTime: 700, timeout: Math.min(ms, remaining()) }) } catch { /* Portale mit Dauerabfragen */ }
}

async function waitForField(page, kind, ms) {
    const end = Math.min(Date.now() + ms, deadline)
    for (;;) {
        const field = await findField(page, kind)
        if (field || Date.now() > end) return field
        await sleep(300)
    }
}

async function type(field, text) {
    await field.element.evaluate(el => { el.focus(); el.value = '' })
    await field.element.click({ count: 3 }).catch(() => {})
    await field.element.type(text, { delay: 15 })
}

/** Zählt die Anfragen der Seite (Seiten, XHR, fetch) */
let requests = 0

async function login(page) {
    let password = await findField(page, 'password')
    if (!password) {
        // Anmeldung liegt hinter einem Knopf oder fragt erst den Benutzernamen
        const opened = await page.evaluate(custom => {
            const own = custom && document.querySelector(custom)
            const link = own || [...document.querySelectorAll('a, button')].find(el => el.getBoundingClientRect().width > 0
                && /^(login|log in|sign in|anmelden|einloggen|zaloguj( się)?|logowanie|mein konto)$/i.test((el.innerText || '').trim()))
            link?.click()
            return !!link
        }, selectors.login || '')
        if (opened) { await settle(page, 6000); password = await waitForField(page, 'password', 4000) }
    }
    const username = await findField(page, 'username')
    if (!password && username) {
        await type(username, job.username)
        await page.keyboard.press('Enter')
        password = await waitForField(page, 'password', 8000)
    } else if (password && username) {
        await type(username, job.username)
    }
    if (!password) throw new StepError('login_form_missing', 'Auf der Seite wurde keine Anmeldemaske gefunden.')
    await type(password, job.password)
    const before = requests
    await Promise.all([
        page.waitForNavigation({ timeout: 8000 }).catch(() => {}),
        selectors.submit ? page.click(selectors.submit) : page.keyboard.press('Enter'),
    ])
    await settle(page)
    // Manche Masken reagieren nicht auf die Eingabetaste. Ging schon eine Anfrage hinaus, war
    // das die Anmeldung: ein zweiter Versuch mit falschem Passwort könnte den Zugang sperren
    if (requests === before && await findField(page, 'password')) {
        await page.evaluate(() => {
            const field = document.querySelector('input[type=password]')
            const form = field?.closest('form') || document
            ;[...form.querySelectorAll('button, input[type=submit]')].find(b => b.getBoundingClientRect().width > 0
                && /login|log in|sign in|anmeld|einlogg|zaloguj|weiter|submit/i.test((b.innerText || b.value || b.type || '')))?.click()
        }).catch(() => {})
        await settle(page)
    }
    if (await findField(page, 'password')) {
        throw new StepError('login_failed', 'Nach dem Anmelden erscheint wieder die Anmeldemaske — Zugangsdaten prüfen. Verlangt das Portal eine Bildprüfung oder einen Code, bitte über die Browser-Erweiterung einrichten.')
    }
}

try {
    if (isPrivate(job.url)) throw new StepError('recipe_error', 'Diese Adresse liegt im eigenen Netz und wird nicht abgerufen.')
    browser = await puppeteer.launch({
        headless: true,
        executablePath: job.chrome,
        args: ['--no-sandbox', '--disable-dev-shm-usage', '--disable-gpu', '--lang=de-DE', '--no-first-run'],
    })
    const page = await browser.newPage()
    await page.setViewport({ width: 1440, height: 1000 })
    await page.setUserAgent({ userAgent: (await browser.userAgent()).replace('Headless', '') })
    await page.setRequestInterception(true)
    page.on('request', request => {
        if (['document', 'xhr', 'fetch'].includes(request.resourceType())) requests++
        const blocked = ['image', 'font', 'media'].includes(request.resourceType())
            || (/^https?:/.test(request.url()) && isPrivate(request.url()))
        ;(blocked ? request.abort() : request.continue()).catch(() => {})
    })

    // Mitschnitt in der Reihenfolge der Anfragen (nicht der Antworten)
    const pending = []
    page.on('response', response => {
        const request = response.request()
        if (!['document', 'xhr', 'fetch'].includes(request.resourceType()) || request.method() === 'OPTIONS') return
        pending.push((async () => {
            const headers = response.headers()
            let body = ''
            try { if (response.status() < 300 || response.status() >= 400) body = await response.text() } catch { /* Antwort verworfen */ }
            const cookies = {}
            for (const line of (headers['set-cookie'] || '').split('\n')) {
                const m = /^\s*([^=;\s]+)=([^;]*)/.exec(line)
                if (m) cookies[m[1]] = m[2]
            }
            return { url: request.url(), method: request.method(), headers: request.headers(), postData: request.postData() ?? null,
                status: response.status(), mime: headers['content-type'] || '', body: body.slice(0, 3_000_000), cookies }
        })())
    })
    const collect = async () => { for (const e of await Promise.all(pending)) entries.push(e) }

    await page.goto(job.url, { waitUntil: 'domcontentloaded', timeout: Math.min(25000, remaining()) })
        .catch(e => { throw new StepError('unreachable', 'Die Seite lädt nicht: ' + e.message.split('\n')[0]) })
    await settle(page, 5000)
    await dismissCookies(page)

    let html = ''
    try {
        if (job.password) await login(page)
        await dismissCookies(page)

        const search = await waitForField(page, 'search', 10000)
        if (!search) throw new StepError('search_field_missing', 'Nach der Anmeldung wurde kein Suchfeld gefunden.')
        const before = pending.length
        await type(search, job.number)
        await page.keyboard.press('Enter')
        await Promise.race([page.waitForNavigation({ timeout: 6000 }).catch(() => {}), sleep(1500)])
        await settle(page, learn ? 12000 : 8000)
        if (pending.length === before) {
            await search.element.evaluate(el => {
                const scope = el.closest('form') || el.parentElement?.parentElement || document
                scope.querySelector('button[type=submit], input[type=submit], button')?.click()
            }).catch(() => {})
            await settle(page, 8000)
        }
        if (learn) await sleep(1500)
        html = await page.content()
    } catch (e) {
        await collect()
        throw e
    }
    await collect()
    await finish({ ok: true, html: html.slice(0, 4_000_000), url: page.url() })
} catch (e) {
    await finish({ ok: false, status: e.status || 'browser_error', message: e.status ? e.message : 'Der Ablauf im Browser ist gescheitert: ' + String(e.message || e).split('\n')[0] })
}
