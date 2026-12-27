// backend/browser-extension/firefox/background.js
//
// Firefox (Chrome und Edge: ../background.js). Drei Aufgaben, jede in einem
// eigenen Tab und nur dort:
//   Aufzeichnen  Der Benutzer zeigt einmal vor, wie er beim Lieferanten sucht;
//                mitgeschnitten wird, bis er in der Leiste auf „Fertig“ klickt.
//   Suchen       Die Erweiterung schlägt eine Teilenummer im Portal nach, in dem
//                der Benutzer angemeldet ist (Ablauf: ../search.js).
//   Bestellen    Die Erweiterung legt Teile im Portal in den Warenkorb (Ablauf:
//                ../cart.js). Kasse und Bestellen drückt sie nie.
// Das Ergebnis geht ausschließlich an die OSERP-Seite, die es angefordert hat.
//
// Firefox kennt die Fernsteuerung nicht, über die Chrome mitschneidet. Hier
// liest die Erweiterung Anfragen und Antworten über webRequest mit; die Antwort
// läuft dabei unverändert an die Seite weiter.

const MAX_BODY = 3_000_000
const MAX_POST = 1_000_000
const CHUNK = 4_000_000
const TYPES = ['main_frame', 'sub_frame', 'xmlhttprequest']

/** laufende Aufzeichnungen: Tab → { texts, stop } */
const recordings = new Map()
let barScript = null

browser.runtime.onConnect.addListener(port => {
    if (port.name === 'search') {
        const run = { started: false, cancelled: false }
        port.onMessage.addListener(message => {
            if (message.type !== 'search' || run.started) return
            run.started = true
            search(port, message.job || {}, run)
        })
        port.onDisconnect.addListener(() => { run.cancelled = true })
        return
    }
    if (port.name === 'cart') {
        const run = { started: false, cancelled: false }
        port.onMessage.addListener(message => {
            // Die Seite bricht ab: die Verbindung bleibt, damit das Ergebnis mit den bis dahin gelegten Zeilen noch ankommt
            if (message.type === 'cancel') run.cancelled = true
            if (message.type !== 'cart' || run.started) return
            run.started = true
            cart(port, message.job || {}, run)
        })
        port.onDisconnect.addListener(() => { run.cancelled = true })
        return
    }
    if (port.name !== 'record') return
    let stop = null
    port.onMessage.addListener(async message => {
        if (message.type === 'cancel') stop?.(false)
        if (message.type !== 'record' || stop) return
        try {
            stop = await record(port, message.url, message.texts || {})
        } catch (error) {
            port.postMessage({ type: 'failed', message: String(error?.message || error) })
        }
    })
    port.onDisconnect.addListener(() => stop?.(false))
})

// Die Leiste im Portal fragt nach ihren Texten und meldet den Klick
browser.runtime.onMessage.addListener((message, sender) => {
    const recording = recordings.get(sender.tab?.id)
    if (!recording) return
    if (message.type === 'bar') return Promise.resolve(recording.texts)
    if (message.type === 'done') recording.stop(true)
    if (message.type === 'cancel') recording.stop(false)
})

/** Formulardaten oder Rohdaten der Anfrage als Text */
function requestText(body) {
    if (body?.formData) {
        const form = new URLSearchParams()
        for (const [name, values] of Object.entries(body.formData)) for (const value of values) form.append(name, value)
        return form.toString()
    }
    if (body?.raw) {
        const decoder = new TextDecoder()
        return body.raw.map(part => part.bytes ? decoder.decode(part.bytes, { stream: true }) : '').join('').slice(0, MAX_POST)
    }
    return null
}

/** Übergibt einen großen Text in Stücken; eine einzelne Nachricht darf nicht beliebig groß sein */
function sendChunks(port, text) {
    for (let i = 0; i < text.length; i += CHUNK) port.postMessage({ type: 'chunk', data: text.slice(i, i + CHUNK) })
}

/**
 * Schneidet den Datenverkehr eines Tabs mit
 *
 * @returns {{stats: () => object, stop: () => Promise<object[]>}} stats: Stand für search.js; stop: beendet und liefert die Einträge
 */
function capture(tabId) {
    const filter = { urls: ['<all_urls>'], tabId, types: TYPES }
    const entries = []
    const current = new Map()
    const reading = new Set()
    const open = new Set()
    const hits = new Map()
    // Abgeschickte Änderungen (alles außer GET) für cart.js: {host, path, status, to}; laufende nach Kennung.
    // path: Pfad und Query der Anfrage; to: Ziel einer Weiterleitung (sonst leer)
    const writes = []
    const writing = new Map()
    const pathOf = (address, base) => { try { const url = new URL(address, base); return url.pathname + url.search } catch { return '' } }
    const written = (requestId, status, to = '') => {
        const write = writing.get(requestId)
        if (write) Object.assign(write, { status, to })
        writing.delete(requestId)
    }
    let requests = 0
    let last = Date.now()
    let check = false

    // Nach einer Weiterleitung kommt dieselbe Kennung noch einmal: neuer Eintrag
    const onRequest = details => {
        const entry = { url: details.url, method: details.method, headers: {}, postData: requestText(details.requestBody),
            form: !!details.requestBody?.formData, status: 0, mime: '', body: '', cookies: {} }
        entries.push(entry)
        current.set(details.requestId, entry)
        open.add(details.requestId)
        requests++
        last = Date.now()
        if (details.method !== 'GET') {
            let host = ''
            try { host = new URL(details.url).hostname } catch { /* keine Adresse */ }
            writes.push({ host, path: pathOf(details.url), status: 0, to: '' })
            writing.set(details.requestId, writes.at(-1))
        }
    }
    const onSend = details => {
        const entry = current.get(details.requestId)
        if (!entry) return
        for (const header of details.requestHeaders || []) {
            // Formulare mit Dateiteilen liefert Firefox nur als Felder: als gewöhnliches Formular übergeben
            const multipart = entry.form && header.name.toLowerCase() === 'content-type' && /^multipart\//i.test(header.value || '')
            entry.headers[header.name] = multipart ? 'application/x-www-form-urlencoded' : header.value || ''
        }
    }
    const onHeaders = details => {
        const where = (details.responseHeaders || []).find(header => header.name.toLowerCase() === 'location')?.value
        written(details.requestId, details.statusCode, where ? pathOf(where, details.url) : '')
        const entry = current.get(details.requestId)
        if (!entry) return
        let type = ''
        for (const header of details.responseHeaders || []) {
            const name = header.name.toLowerCase()
            if (name === 'content-type') type = header.value || ''
            // Ziel der Weiterleitung: dort steht nach manchen Anmeldungen das Token hinter „#“
            if (name === 'location') entry.location = header.value || ''
            // Das Portal verlangt eine Sicherheitsprüfung
            if (name === 'cf-mitigated') check = true
            if (name !== 'set-cookie') continue
            for (const cookie of (header.value || '').split('\n')) {
                const m = /^\s*([^=;\s]+)=([^;]*)/.exec(cookie)
                if (m) entry.cookies[m[1]] = m[2]
            }
        }
        entry.status = details.statusCode
        entry.mime = type.split(';')[0].trim().toLowerCase()
        if ((details.statusCode >= 300 && details.statusCode < 400) || /^(image|font|audio|video)\//.test(entry.mime)) return

        let decoder
        try { decoder = new TextDecoder(/charset=["']?([\w-]+)/i.exec(type)?.[1] || 'utf-8') } catch { decoder = new TextDecoder() }
        const stream = browser.webRequest.filterResponseData(details.requestId)
        const done = new Promise(resolve => {
            stream.ondata = event => {
                stream.write(event.data)
                if (entry.body.length < MAX_BODY) entry.body += decoder.decode(event.data, { stream: true })
            }
            stream.onstop = () => {
                stream.close()
                if (entry.status >= 200 && entry.status < 300) {
                    const key = oserpUrlKey(entry.url)
                    hits.set(key, (hits.get(key) || 0) + 1)
                }
                resolve()
            }
            stream.onerror = () => resolve()
        })
        reading.add(done)
        done.then(() => reading.delete(done))
    }
    const onEnd = details => {
        // Ohne Antwort zu Ende: gescheitert
        written(details.requestId, -1)
        open.delete(details.requestId)
        last = Date.now()
    }

    browser.webRequest.onBeforeRequest.addListener(onRequest, filter, ['requestBody'])
    browser.webRequest.onSendHeaders.addListener(onSend, filter, ['requestHeaders'])
    browser.webRequest.onHeadersReceived.addListener(onHeaders, filter, ['blocking', 'responseHeaders'])
    browser.webRequest.onCompleted.addListener(onEnd, filter)
    browser.webRequest.onErrorOccurred.addListener(onEnd, filter)

    return {
        stats: () => ({ requests, open: open.size, last, check, hits: new Map(hits), writes: writes.map(write => ({ ...write })) }),
        async stop() {
            // Antworten, die noch laufen, zu Ende lesen — aber nicht auf eine Dauerverbindung warten
            await Promise.race([Promise.all(reading), new Promise(resolve => setTimeout(resolve, 2000))])
            browser.webRequest.onBeforeRequest.removeListener(onRequest)
            browser.webRequest.onSendHeaders.removeListener(onSend)
            browser.webRequest.onHeadersReceived.removeListener(onHeaders)
            browser.webRequest.onCompleted.removeListener(onEnd)
            browser.webRequest.onErrorOccurred.removeListener(onEnd)
            return entries.map(({ form, ...entry }) => ({ ...entry, body: entry.body.slice(0, MAX_BODY) }))
        },
    }
}

/**
 * Öffnet einen Tab im Hintergrund, schneidet mit und stellt den „driver“ für search.js und cart.js
 *
 * @param {{cancelled: boolean}} run
 * @returns {Promise<{tab: object, closed: boolean, traffic: object, driver: object, release: Function}>} release: hört nicht mehr auf das Schließen des Tabs
 */
async function openPortal(run) {
    const tab = await browser.tabs.create({ url: 'about:blank', active: false })
    const portal = { tab, closed: false }
    const onClosed = id => {
        if (id !== tab.id) return
        portal.closed = true
        run.cancelled = true
    }
    browser.tabs.onRemoved.addListener(onClosed)
    portal.release = () => browser.tabs.onRemoved.removeListener(onClosed)
    portal.traffic = capture(tab.id)
    // Der Pilot muss nach jedem Seitenwechsel neu in den Tab. once: kein zweiter Versuch — bleibt die Antwort
    // aus, kann die Aktion trotzdem gelaufen sein (cart.js: Druck auf „In den Warenkorb“)
    const pilot = async (action, args, once = false) => {
        for (const inject of once ? [false] : [false, true]) {
            try {
                if (inject) await browser.tabs.executeScript(tab.id, { file: 'pilot.js', runAt: 'document_start' })
                return await browser.tabs.sendMessage(tab.id, { pilot: action, args }, { frameId: 0 })
            } catch { /* die Seite lädt gerade */ }
        }
        return null
    }
    portal.driver = { go: url => browser.tabs.update(tab.id, { url }), pilot, stats: portal.traffic.stats }
    return portal
}

/**
 * Sucht eine Teilenummer im Portal, in einem Tab im Hintergrund (Ablauf: search.js)
 *
 * @param {{url: string, number: string, expect?: string[], page?: boolean, learn?: boolean}} job
 * @param {{cancelled: boolean}} run
 */
async function search(port, job, run) {
    const started = Date.now()
    let result
    let entries = []
    let portal = null
    try {
        portal = await openPortal(run)
        try {
            result = await oserpSearch(portal.driver, job, () => run.cancelled)
        } finally {
            entries = await portal.traffic.stop()
        }
    } catch (error) {
        result = { ok: false, status: 'browser_error', message: String(error?.message || error) }
    }
    portal?.release()
    if (portal && !portal.closed) browser.tabs.remove(portal.tab.id).catch(() => {})
    try {
        sendChunks(port, JSON.stringify({ ...result, entries: result.ok ? oserpSearchEntries(entries, job) : [], ms: Date.now() - started }))
        port.postMessage({ type: 'searched' })
    } catch { /* OSERP-Seite wurde geschlossen */ }
}

/**
 * Legt Teile im Portal in den Warenkorb (Ablauf: cart.js). Der Tab arbeitet im Hintergrund. Hat sich im
 * Warenkorb etwas getan oder will das Portal eine Anmeldung, bleibt er offen und kommt nach vorn:
 * Ansehen und Abschicken der Bestellung ist Sache des Benutzers.
 *
 * @param {{url: string, lines: {id: number|string, number: string, brand?: string, qty?: number}[]}} job
 * @param {{cancelled: boolean}} run
 */
async function cart(port, job, run) {
    let result
    let portal = null
    try {
        portal = await openPortal(run)
        try {
            result = await oserpCart(portal.driver, job, () => run.cancelled, (line, status) => {
                try { port.postMessage({ type: 'progress', line, status }) } catch { /* OSERP-Seite wurde geschlossen */ }
            })
        } finally {
            await portal.traffic.stop()
        }
    } catch (error) {
        result = { ok: false, status: 'browser_error', lines: [], message: String(error?.message || error) }
    }
    // Der Abbruch kam, nachdem cart.js fertig war, aber bevor das Ergebnis abgeschickt ist: es lautet trotzdem cancelled
    if (run.cancelled && result.status === 'ok') result = { ...result, ok: false, status: 'cancelled' }
    portal?.release()
    if (portal && !portal.closed && (result.touched || result.status === 'portal_login')) {
        browser.tabs.update(portal.tab.id, { active: true }).then(tab => browser.windows.update(tab.windowId, { focused: true })).catch(() => {})
    } else if (portal && !portal.closed) {
        browser.tabs.remove(portal.tab.id).catch(() => {})
    }
    try {
        port.postMessage({ type: 'carted', result: { ok: result.ok, status: result.status, lines: result.lines || [] } })
    } catch { /* OSERP-Seite wurde geschlossen */ }
}

async function record(port, url, texts) {
    const tab = await browser.tabs.create({ url: 'about:blank' })
    const traffic = capture(tab.id)
    let finished = false
    const onClosed = id => { if (id === tab.id) stop(false, true) }

    async function stop(success, closed = false) {
        if (finished) return
        finished = true
        const entries = await traffic.stop()
        browser.tabs.onRemoved.removeListener(onClosed)
        recordings.delete(tab.id)
        if (!recordings.size && barScript) {
            barScript.then(script => script.unregister()).catch(() => {})
            barScript = null
        }
        try {
            if (success) {
                sendChunks(port, JSON.stringify({ entries: entries.filter(e => !/^(image|font|audio|video)\/|css|javascript/.test(e.mime)) }))
                port.postMessage({ type: 'recorded' })
            } else {
                port.postMessage({ type: 'cancelled' })
            }
        } catch { /* OSERP-Seite wurde geschlossen */ }
        if (!closed) browser.tabs.remove(tab.id).catch(() => {})
        if (port.sender?.tab) browser.tabs.update(port.sender.tab.id, { active: true }).catch(() => {})
    }

    browser.tabs.onRemoved.addListener(onClosed)
    recordings.set(tab.id, { texts, stop })
    try {
        barScript ??= browser.contentScripts.register({ matches: ['<all_urls>'], js: [{ file: 'bar.js' }, { file: 'bar-start.js' }], runAt: 'document_start' })
        await barScript
        await browser.tabs.update(tab.id, { url })
    } catch (error) {
        await stop(false)
        throw error
    }
    port.postMessage({ type: 'started' })
    return stop
}
