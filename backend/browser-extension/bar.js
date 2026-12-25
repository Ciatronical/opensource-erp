// backend/browser-extension/bar.js
//
// Leiste unten im Lieferantenportal, während aufgezeichnet wird. Gemeinsam für
// Chrome (background.js setzt sie in die Seite) und Firefox (firefox/bar-start.js).
// Ohne innerHTML und ohne <style>: beides sperren manche Portale per
// Sicherheitsrichtlinie, die Leiste stünde dann unformatiert am Seitenende.

/**
 * @param {{hint: string, done: string, cancel: string, sending: string}} texts
 * @param {(type: 'done'|'cancel') => void} send meldet den Klick an die Erweiterung
 */
function oserpBar(texts, send) {
    if (window.top !== window || !document.documentElement || document.getElementById('oserp-bar')) return
    const make = (tag, style, text = '') => {
        const element = document.createElement(tag)
        Object.assign(element.style, style)
        element.textContent = text
        return element
    }
    const font = 'system-ui, sans-serif'
    const button = { border: '0', borderRadius: '6px', padding: '8px 16px', font: `600 15px ${font}`, cursor: 'pointer' }
    const box = make('div', {
        position: 'fixed', zIndex: '2147483647', left: '50%', bottom: '16px', transform: 'translateX(-50%)', display: 'flex', gap: '14px',
        alignItems: 'center', padding: '12px 18px', borderRadius: '10px', background: '#1976d2', color: '#fff',
        font: `15px/1.4 ${font}`, boxShadow: '0 4px 18px rgba(0,0,0,.35)',
    })
    const done = make('button', { ...button, background: '#fff', color: '#1976d2' }, texts.done)
    const cancel = make('button', { ...button, background: 'transparent', color: '#fff' }, texts.cancel)
    done.addEventListener('click', () => { done.textContent = texts.sending; send('done') })
    cancel.addEventListener('click', () => send('cancel'))
    box.append(make('span', {}, texts.hint), done, cancel)

    // Abgeschotteter Bereich: das Portal kann die Leiste weder umgestalten noch auslesen
    const host = document.createElement('div')
    host.id = 'oserp-bar'
    host.attachShadow({ mode: 'closed' }).append(box)
    document.documentElement.append(host)
}
