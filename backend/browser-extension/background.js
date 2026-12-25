// backend/browser-extension/background.js
//
// Chrome und Edge (Firefox: firefox/background.js). Drei Aufgaben, jede in
// einem eigenen Tab und nur dort:
//   Aufzeichnen  Der Benutzer zeigt einmal vor, wie er beim Lieferanten sucht;
//                mitgeschnitten wird, bis er in der Leiste auf „Fertig“ klickt.
//   Suchen       Die Erweiterung schlägt eine Teilenummer im Portal nach, in dem
//                der Benutzer angemeldet ist (Ablauf: search.js).
//   Bestellen    Die Erweiterung legt Teile im Portal in den Warenkorb (Ablauf:
//                cart.js). Kasse und Bestellen drückt sie nie.
// Das Ergebnis geht ausschließlich an die OSERP-Seite, die es angefordert hat.

importScripts('bar.js', 'pilot.js', 'search.js', 'cart.js')

const MAX_BODY = 3_000_000
const CHUNK = 4_000_000

chrome.runtime.onConnect.addListener(port => {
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

/** Übergibt einen großen Text in Stücken; eine einzelne Nachricht darf nicht beliebig groß sein */
function sendChunks(port, text) {
    for (let i = 0; i < text.length; i += CHUNK) port.postMessage({ type: 'chunk', data: text.slice(i, i + CHUNK) })
}

/**
 * Schneidet den Datenverkehr eines Tabs über die Fernsteuerung des Browsers mit
 *
 * @param {number} tabId
 * @param {{onBinding?: (payload: string) => void, onDetach?: () => void}} hooks Klick in der Leiste; Tab zu oder Mitschnitt in der Chrome-Leiste beendet
 * @returns {Promise<{send: Function, stats: () => object, stop: (detached?: boolean) => Promise<object[]>}>}
 */
async function capture(tabId, hooks = {}) {
    const target = { tabId }
    const send = (method, params) => chrome.debugger.sendCommand(target, method, params)
    const entries = new Map()
    const bodies = []
    const open = new Set()
    const hits = new Map()
    // Abgeschickte Änderungen (alles außer GET) für cart.js: {host, path, status, to}; laufende nach Kennung.
    // path: Pfad und Query der Anfrage; to: Ziel einer Weiterleitung (sonst leer)
    const writes = []
    const writing = new Map()
    const pathOf = address => { try { const url = new URL(address); return url.pathname + url.search } catch { return '' } }
    const written = (requestId, status, to = '') => {
        const write = writing.get(requestId)
        if (write) Object.assign(write, { status, to })
        writing.delete(requestId)
    }
    let requests = 0
    let last = Date.now()
    let check = false

    const applyResponse = (entry, response) => {
        if (entry) Object.assign(entry, { status: response.status, mime: response.mimeType || '' })
        // Das Portal verlangt eine Sicherheitsprüfung
        if (Object.keys(response.headers || {}).some(name => name.toLowerCase() === 'cf-mitigated')) check = true
    }
    const onEvent = (source, method, params) => {
        if (source.tabId !== tabId) return
        if (method === 'Runtime.bindingCalled' && params.name === 'oserpRecorder') hooks.onBinding?.(params.payload)
        if (method === 'Network.requestWillBeSent') {
            // Weiterleitung: der bisherige Eintrag ist fertig, die Kennung wird wiederverwendet
            const previous = entries.get(params.requestId)
            if (params.redirectResponse) written(params.requestId, params.redirectResponse.status, pathOf(params.request.url))
            if (previous && params.redirectResponse) {
                applyResponse(previous, params.redirectResponse)
                // Ziel der Weiterleitung: dort steht nach manchen Anmeldungen das Token hinter „#“
                previous.location = Object.entries(params.redirectResponse.headers || {}).find(([name]) => name.toLowerCase() === 'location')?.[1] || ''
                entries.delete(params.requestId)
                entries.set(params.requestId + '#' + entries.size, previous)
            }
            if (!['Document', 'XHR', 'Fetch'].includes(params.type)) return
            const entry = { url: params.request.url + (params.request.urlFragment || ''), method: params.request.method, headers: params.request.headers,
                postData: params.request.postData ?? null, status: 0, mime: '', body: '', cookies: {} }
            entries.set(params.requestId, entry)
            open.add(params.requestId)
            requests++
            last = Date.now()
            if (params.request.method !== 'GET') {
                let host = ''
                try { host = new URL(params.request.url).hostname } catch { /* keine Adresse */ }
                writes.push({ host, path: pathOf(params.request.url), status: 0, to: '' })
                writing.set(params.requestId, writes.at(-1))
            }
            if (params.request.hasPostData && entry.postData === null) {
                bodies.push(send('Network.getRequestPostData', { requestId: params.requestId }).then(r => { entry.postData = r.postData }).catch(() => {}))
            }
        }
        if (method === 'Network.requestWillBeSentExtraInfo') {
            const entry = entries.get(params.requestId)
            if (entry) entry.headers = { ...entry.headers, ...params.headers }
        }
        if (method === 'Network.responseReceived') {
            applyResponse(entries.get(params.requestId), params.response)
            written(params.requestId, params.response.status)
        }
        if (method === 'Network.responseReceivedExtraInfo') {
            const entry = entries.get(params.requestId)
            if (!entry) return
            const line = Object.entries(params.headers).find(([name]) => name.toLowerCase() === 'set-cookie')?.[1] || ''
            for (const cookie of line.split('\n')) {
                const m = /^\s*([^=;\s]+)=([^;]*)/.exec(cookie)
                if (m) entry.cookies[m[1]] = m[2]
            }
        }
        if (method === 'Network.loadingFailed') {
            written(params.requestId, -1)
            if (open.delete(params.requestId)) last = Date.now()
        }
        if (method === 'Network.loadingFinished') {
            const entry = entries.get(params.requestId)
            if (!entry) return
            bodies.push(send('Network.getResponseBody', { requestId: params.requestId }).then(r => {
                const text = r.base64Encoded ? new TextDecoder().decode(Uint8Array.from(atob(r.body), c => c.charCodeAt(0))) : r.body
                entry.body = text.slice(0, MAX_BODY)
                if (entry.status >= 200 && entry.status < 300) {
                    const key = oserpUrlKey(entry.url)
                    hits.set(key, (hits.get(key) || 0) + 1)
                }
            }).catch(() => {}).then(() => {
                open.delete(params.requestId)
                last = Date.now()
            }))
        }
    }
    const onDetach = source => { if (source.tabId === tabId) hooks.onDetach?.() }

    chrome.debugger.onEvent.addListener(onEvent)
    chrome.debugger.onDetach.addListener(onDetach)
    try {
        await chrome.debugger.attach(target, '1.3')
        await send('Network.enable', { maxPostDataSize: 1_000_000, maxTotalBufferSize: 100_000_000, maxResourceBufferSize: 10_000_000 })
        await send('Page.enable')
        await send('Runtime.enable')
    } catch (error) {
        chrome.debugger.onEvent.removeListener(onEvent)
        chrome.debugger.onDetach.removeListener(onDetach)
        throw error
    }

    return {
        send,
        stats: () => ({ requests, open: open.size, last, check, hits: new Map(hits), writes: writes.map(write => ({ ...write })) }),
        async stop(detached = false) {
            // Nicht auf eine Antwort warten, die nie endet
            await Promise.race([Promise.all(bodies), new Promise(resolve => setTimeout(resolve, 2000))])
            chrome.debugger.onEvent.removeListener(onEvent)
            chrome.debugger.onDetach.removeListener(onDetach)
            if (!detached) await chrome.debugger.detach(target).catch(() => {})
            return [...entries.values()]
        },
    }
}

/**
 * Öffnet einen Tab im Hintergrund, schneidet mit und stellt den „driver“ für search.js und cart.js
 *
 * @param {{cancelled: boolean}} run
 * @returns {Promise<{tab: object, gone: boolean, traffic: object, driver: object}>} gone: Tab zu oder Mitschnitt in der Chrome-Leiste beendet
 */
async function openPortal(run) {
    const tab = await chrome.tabs.create({ url: 'about:blank', active: false })
    const portal = { tab, gone: false }
    try {
        portal.traffic = await capture(tab.id, { onDetach: () => { portal.gone = true; run.cancelled = true } })
    } catch (error) {
        chrome.tabs.remove(tab.id).catch(() => {})
        throw error
    }
    // pilot.js läuft in der Seite selbst; während eines Seitenwechsels gibt es keine Antwort
    const pilot = async (action, args) => {
        try {
            const answer = await portal.traffic.send('Runtime.evaluate', {
                expression: `(${oserpPilot})(${JSON.stringify(action)}, ${JSON.stringify(args || {})})`, returnByValue: true, awaitPromise: true,
            })
            return answer.exceptionDetails ? null : answer.result?.value ?? null
        } catch { return null }
    }
    portal.driver = { go: url => portal.traffic.send('Page.navigate', { url }), pilot, stats: portal.traffic.stats }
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
            entries = await portal.traffic.stop(portal.gone)
        }
    } catch (error) {
        result = { ok: false, status: 'browser_error', message: String(error?.message || error) }
    }
    if (portal) chrome.tabs.remove(portal.tab.id).catch(() => {})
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
            await portal.traffic.stop(portal.gone)
        }
    } catch (error) {
        result = { ok: false, status: 'browser_error', lines: [], message: String(error?.message || error) }
    }
    // Der Abbruch kam, nachdem cart.js fertig war, aber bevor das Ergebnis abgeschickt ist: es lautet trotzdem cancelled
    if (run.cancelled && result.status === 'ok') result = { ...result, ok: false, status: 'cancelled' }
    // Der Abbruch kam, nachdem cart.js fertig war, aber bevor das Ergebnis abgeschickt ist: es lautet trotzdem cancelled
    if (run.cancelled && result.status === 'ok') result = { ...result, ok: false, status: 'cancelled' }
    if (portal && (result.touched || result.status === 'portal_login')) {
        chrome.tabs.update(portal.tab.id, { active: true }).then(tab => chrome.windows.update(tab.windowId, { focused: true })).catch(() => {})
    } else if (portal) {
        chrome.tabs.remove(portal.tab.id).catch(() => {})
    }
    try {
        port.postMessage({ type: 'carted', result: { ok: result.ok, status: result.status, lines: result.lines || [] } })
    } catch { /* OSERP-Seite wurde geschlossen */ }
}

async function record(port, url, texts) {
    const tab = await chrome.tabs.create({ url: 'about:blank' })
    let finished = false

    // Die Leiste läuft in der Seite selbst und meldet den Klick über die Bindung oserpRecorder
    const script = `(${oserpBar})(${JSON.stringify(texts)}, type => window.oserpRecorder(type))`
    const inject = `{ const run = () => ${script}; run(); addEventListener('DOMContentLoaded', run); addEventListener('load', run) }`

    const traffic = await capture(tab.id, { onBinding: payload => stop(payload === 'done'), onDetach: () => stop(false, true) })

    async function stop(success, detached = false) {
        if (finished) return
        finished = true
        const entries = await traffic.stop(detached)
        try {
            if (success) {
                sendChunks(port, JSON.stringify({ entries: entries.filter(e => !/^(image|font|audio|video)\/|css|javascript/.test(e.mime)) }))
                port.postMessage({ type: 'recorded' })
            } else {
                port.postMessage({ type: 'cancelled' })
            }
        } catch { /* OSERP-Seite wurde geschlossen */ }
        if (!detached) chrome.tabs.remove(tab.id).catch(() => {})
        if (port.sender?.tab) chrome.tabs.update(port.sender.tab.id, { active: true }).catch(() => {})
    }

    await traffic.send('Runtime.addBinding', { name: 'oserpRecorder' })
    await traffic.send('Page.addScriptToEvaluateOnNewDocument', { source: inject })
    await traffic.send('Page.navigate', { url })
    port.postMessage({ type: 'started' })
    return stop
}
