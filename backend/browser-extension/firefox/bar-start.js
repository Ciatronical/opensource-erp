// backend/browser-extension/firefox/bar-start.js
//
// Läuft nur, solange aufgezeichnet wird (background.js meldet das Skript dann
// an), und zeigt die Leiste ausschließlich in dem Tab, der aufgezeichnet wird.

(async () => {
    if (window.top !== window) return
    let texts = null
    try { texts = await browser.runtime.sendMessage({ type: 'bar' }) } catch { return }
    if (!texts) return
    const run = () => oserpBar(texts, type => browser.runtime.sendMessage({ type }).catch(() => {}))
    run()
    addEventListener('DOMContentLoaded', run)
    addEventListener('load', run)
})()
