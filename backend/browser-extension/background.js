// backend/browser-extension/background.js
//
// Öffnet das Lieferantenportal in einem neuen Tab und schneidet dort — und nur
// dort — den Datenverkehr mit, bis der Benutzer in der eingeblendeten Leiste
// auf „Fertig“ klickt. Das Ergebnis geht ausschließlich an die OSERP-Seite,
// die die Aufzeichnung gestartet hat.

const MAX_BODY = 3_000_000
const CHUNK = 4_000_000

chrome.runtime.onConnect.addListener(port => {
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

/** Leiste oben im Portal; läuft in einem abgeschotteten Bereich der Seite */
function bar(texts) {
    if (window.top !== window || document.getElementById('oserp-bar')) return
    const host = document.createElement('div')
    host.id = 'oserp-bar'
    const root = host.attachShadow({ mode: 'closed' })
    root.innerHTML = `
        <style>
            div { position: fixed; z-index: 2147483647; left: 50%; bottom: 16px; transform: translateX(-50%); display: flex; gap: 14px;
                  align-items: center; padding: 12px 18px; border-radius: 10px; background: #1976d2; color: #fff;
                  font: 15px/1.4 system-ui, sans-serif; box-shadow: 0 4px 18px rgba(0,0,0,.35) }
            button { border: 0; border-radius: 6px; padding: 8px 16px; font: 600 15px system-ui, sans-serif; cursor: pointer; background: #fff; color: #1976d2 }
            button + button { background: transparent; color: #fff }
        </style>
        <div><span></span><button></button><button></button></div>`
    const [done, cancel] = root.querySelectorAll('button')
    root.querySelector('span').textContent = texts.hint
    done.textContent = texts.done
    cancel.textContent = texts.cancel
    done.onclick = () => { done.textContent = texts.sending; window.oserpRecorder('done') }
    cancel.onclick = () => window.oserpRecorder('cancel')
    document.documentElement.append(host)
}

async function record(port, url, texts) {
    const tab = await chrome.tabs.create({ url: 'about:blank' })
    const target = { tabId: tab.id }
    const send = (method, params) => chrome.debugger.sendCommand(target, method, params)
    const entries = new Map()
    const bodies = []
    let finished = false

    const script = `(${bar})(${JSON.stringify(texts)})`
    const inject = `document.documentElement ? ${script} : addEventListener('DOMContentLoaded', () => ${script}); addEventListener('load', () => ${script})`

    const onEvent = (source, method, params) => {
        if (source.tabId !== tab.id) return
        if (method === 'Runtime.bindingCalled' && params.name === 'oserpRecorder') stop(params.payload === 'done')
        if (method === 'Network.requestWillBeSent') {
            // Weiterleitung: der bisherige Eintrag ist fertig, die Kennung wird wiederverwendet
            const previous = entries.get(params.requestId)
            if (previous && params.redirectResponse) {
                applyResponse(previous, params.redirectResponse)
                entries.delete(params.requestId)
                entries.set(params.requestId + '#' + entries.size, previous)
            }
            if (!['Document', 'XHR', 'Fetch'].includes(params.type)) return
            const entry = { url: params.request.url, method: params.request.method, headers: params.request.headers,
                postData: params.request.postData ?? null, status: 0, mime: '', body: '', cookies: {} }
            entries.set(params.requestId, entry)
            if (params.request.hasPostData && entry.postData === null) {
                bodies.push(send('Network.getRequestPostData', { requestId: params.requestId }).then(r => { entry.postData = r.postData }).catch(() => {}))
            }
        }
        if (method === 'Network.requestWillBeSentExtraInfo') {
            const entry = entries.get(params.requestId)
            if (entry) entry.headers = { ...entry.headers, ...params.headers }
        }
        if (method === 'Network.responseReceived') applyResponse(entries.get(params.requestId), params.response)
        if (method === 'Network.responseReceivedExtraInfo') {
            const entry = entries.get(params.requestId)
            if (!entry) return
            const line = Object.entries(params.headers).find(([name]) => name.toLowerCase() === 'set-cookie')?.[1] || ''
            for (const cookie of line.split('\n')) {
                const m = /^\s*([^=;\s]+)=([^;]*)/.exec(cookie)
                if (m) entry.cookies[m[1]] = m[2]
            }
        }
        if (method === 'Network.loadingFinished') {
            const entry = entries.get(params.requestId)
            if (!entry) return
            bodies.push(send('Network.getResponseBody', { requestId: params.requestId }).then(r => {
                const text = r.base64Encoded ? new TextDecoder().decode(Uint8Array.from(atob(r.body), c => c.charCodeAt(0))) : r.body
                entry.body = text.slice(0, MAX_BODY)
            }).catch(() => {}))
        }
    }
    const applyResponse = (entry, response) => {
        if (entry) Object.assign(entry, { status: response.status, mime: response.mimeType || '' })
    }
    // Tab geschlossen oder Aufzeichnung in der Chrome-Leiste beendet
    const onDetach = source => { if (source.tabId === tab.id) stop(false, true) }

    async function stop(success, detached = false) {
        if (finished) return
        finished = true
        await Promise.all(bodies)
        chrome.debugger.onEvent.removeListener(onEvent)
        chrome.debugger.onDetach.removeListener(onDetach)
        if (!detached) await chrome.debugger.detach(target).catch(() => {})
        try {
            if (success) {
                const text = JSON.stringify({ entries: [...entries.values()].filter(e => !/^(image|font|audio|video)\/|css|javascript/.test(e.mime)) })
                for (let i = 0; i < text.length; i += CHUNK) port.postMessage({ type: 'chunk', data: text.slice(i, i + CHUNK) })
                port.postMessage({ type: 'recorded' })
            } else {
                port.postMessage({ type: 'cancelled' })
            }
        } catch { /* OSERP-Seite wurde geschlossen */ }
        if (!detached) chrome.tabs.remove(tab.id).catch(() => {})
        if (port.sender?.tab) chrome.tabs.update(port.sender.tab.id, { active: true }).catch(() => {})
    }

    chrome.debugger.onEvent.addListener(onEvent)
    chrome.debugger.onDetach.addListener(onDetach)
    await chrome.debugger.attach(target, '1.3')
    await send('Network.enable', { maxPostDataSize: 1_000_000, maxTotalBufferSize: 100_000_000, maxResourceBufferSize: 10_000_000 })
    await send('Page.enable')
    await send('Runtime.enable')
    await send('Runtime.addBinding', { name: 'oserpRecorder' })
    await send('Page.addScriptToEvaluateOnNewDocument', { source: inject })
    await send('Page.navigate', { url })
    port.postMessage({ type: 'started' })
    return stop
}
