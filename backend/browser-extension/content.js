// backend/browser-extension/content.js
//
// Für alle Browser. Läuft nur auf der eigenen OSERP-Adresse (manifest.json wird beim
// Herunterladen darauf zugeschnitten) und vermittelt zwischen der Seite und
// background.js: Aufzeichnen eines Ablaufs, Suchen im Portal und Teile in den
// Warenkorb des Portals legen.

const reply = message => window.postMessage({ from: 'oserp-extension', ...message }, location.origin)
// „search“: diese Fassung kann im Portal suchen (ältere konnten nur aufzeichnen);
// „cart“: sie kann Teile in den Warenkorb legen;
// „version“: damit die Seite erkennt, ob eine neuere, signierte Fassung bereitliegt
const ready = () => reply({ type: 'ready', search: true, cart: true, version: chrome.runtime.getManifest().version })

let port = null
/** laufende Suchen: Kennung der Seite → Verbindung zum Hintergrund */
const searches = new Map()
/** laufende Aufträge „in den Warenkorb“: Kennung der Seite → Verbindung zum Hintergrund */
const carts = new Map()
/** Aufträge, die abgebrochen werden: Kennung → Zeitgeber, der die Verbindung nach ein paar Sekunden löst */
const cancelling = new Map()

/** Sammelt die Stücke einer großen Antwort; liefert bei der Schlussnachricht den ganzen Text */
function collect(connection, last, done) {
    const chunks = []
    connection.onMessage.addListener(message => {
        if (message.type === 'chunk') { chunks.push(message.data); return }
        done(message.type === last ? chunks.join('') : null, message)
    })
}

window.addEventListener('message', event => {
    if (event.source !== window || event.origin !== location.origin || event.data?.from !== 'oserp-page') return
    const { type, url, texts, id, job } = event.data
    if (type === 'ping') ready()
    if (type === 'cancel') port?.postMessage({ type: 'cancel' })
    if (type === 'record' && /^https?:\/\//i.test(url || '')) {
        port?.disconnect()
        port = chrome.runtime.connect({ name: 'record' })
        collect(port, 'recorded', (recording, message) => reply(recording === null ? message : { type: 'recorded', recording }))
        port.onDisconnect.addListener(() => { port = null })
        port.postMessage({ type: 'record', url, texts })
    }
    if (type === 'search' && typeof id === 'string' && /^https?:\/\//i.test(job?.url || '') && !searches.has(id)) {
        const connection = chrome.runtime.connect({ name: 'search' })
        searches.set(id, connection)
        let answered = false
        collect(connection, 'searched', capture => {
            if (capture === null) return
            answered = true
            searches.delete(id)
            reply({ type: 'searched', id, capture })
            connection.disconnect()
        })
        // Hintergrund neu geladen oder beendet, bevor ein Ergebnis kam
        connection.onDisconnect.addListener(() => {
            searches.delete(id)
            if (!answered) reply({ type: 'searched', id, capture: JSON.stringify({ ok: false, status: 'browser_error', entries: [] }) })
        })
        connection.postMessage({ type: 'search', job: { url: job.url, number: String(job.number || ''), expect: job.expect, page: !!job.page, learn: !!job.learn } })
    }
    // Trennen bricht die Suche ab; der Hintergrund schließt den Tab
    if (type === 'cancel_search') searches.get(id)?.disconnect()

    if (type === 'cart' && typeof id === 'string' && /^https?:\/\//i.test(job?.url || '') && Array.isArray(job.lines) && !carts.has(id)) {
        const connection = chrome.runtime.connect({ name: 'cart' })
        carts.set(id, connection)
        let answered = false
        connection.onMessage.addListener(message => {
            if (message.type === 'progress') reply({ type: 'cart_progress', id, line: message.line, status: message.status })
            if (message.type !== 'carted') return
            answered = true
            carts.delete(id)
            clearTimeout(cancelling.get(id))
            cancelling.delete(id)
            reply({ type: 'carted', id, result: message.result })
            connection.disconnect()
        })
        // Hintergrund neu geladen oder beendet, bevor ein Ergebnis kam
        connection.onDisconnect.addListener(() => {
            if (carts.get(id) === connection) carts.delete(id)
            clearTimeout(cancelling.get(id))
            cancelling.delete(id)
            if (!answered) reply({ type: 'carted', id, result: { ok: false, status: 'browser_error', lines: [] } })
        })
        // Die Menge geht unverändert weiter (keine Rundung, keine Vorgabe 1): cart.js legt nur ganze Mengen ab 1 ins Portal
        connection.postMessage({ type: 'cart', job: { url: job.url, lines: job.lines.slice(0, 100).map(line => ({
            id: line?.id, number: String(line?.number || '').slice(0, 80), brand: String(line?.brand || '').slice(0, 80), qty: Number(line?.qty),
        })) } })
    }
    // Abbrechen: die Erweiterung hört nach der laufenden Zeile auf und meldet trotzdem ihr Ergebnis (status
    // „cancelled“, die bis dahin erreichten Zeilen). Die Verbindung bleibt dafür bis zur Antwort stehen; kommt
    // sie nicht, bekommt die Seite nach ein paar Sekunden ein leeres Ergebnis. Was schon im Warenkorb liegt,
    // bleibt dort: der Hintergrund holt den Tab dann nach vorn
    if (type === 'cancel_cart') {
        const connection = carts.get(id)
        if (!connection || cancelling.has(id)) return
        cancelling.set(id, setTimeout(() => {
            cancelling.delete(id)
            if (carts.get(id) !== connection) return
            carts.delete(id)
            reply({ type: 'carted', id, result: { ok: false, status: 'cancelled', lines: [] } })
            connection.disconnect()
        }, 15_000))
        try { connection.postMessage({ type: 'cancel' }) } catch { /* schon getrennt */ }
    }
})

ready()
