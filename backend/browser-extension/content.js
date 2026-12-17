// backend/browser-extension/content.js
//
// Läuft nur auf der eigenen OSERP-Adresse (manifest.json wird beim
// Herunterladen darauf zugeschnitten) und vermittelt zwischen der Seite und
// background.js.

const reply = message => window.postMessage({ from: 'oserp-extension', ...message }, location.origin)

let port = null

window.addEventListener('message', event => {
    if (event.source !== window || event.origin !== location.origin || event.data?.from !== 'oserp-page') return
    const { type, url, texts } = event.data
    if (type === 'ping') reply({ type: 'ready' })
    if (type === 'cancel') port?.postMessage({ type: 'cancel' })
    if (type === 'record' && /^https?:\/\//i.test(url || '')) {
        port?.disconnect()
        // Aufzeichnungen sind größer als eine einzelne Nachricht sein darf: in Stücken
        const chunks = []
        port = chrome.runtime.connect({ name: 'record' })
        port.onMessage.addListener(message => {
            if (message.type === 'chunk') { chunks.push(message.data); return }
            if (message.type === 'recorded') reply({ type: 'recorded', recording: chunks.join('') })
            else reply(message)
        })
        port.onDisconnect.addListener(() => { port = null })
        port.postMessage({ type: 'record', url, texts })
    }
})

reply({ type: 'ready' })
