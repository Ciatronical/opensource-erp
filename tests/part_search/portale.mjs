// tests/part_search/portale.mjs
//
// Nachgebaute Lieferantenportale für den Test der Online-Teilesuche. Jedes
// steht für eine Bauart, die bei echten Portalen vorkommt:
//   /formular  Anmeldeformular mit CSRF-Schlüssel, JSON-Suche, Preise in einer zweiten Abfrage, PLN
//   /html      klassische Seiten: Anmeldung per Formular, Trefferliste als Tabelle, EUR
//   /token     Einzelseiten-Anwendung: Anmeldung liefert ein Token, Suche als POST mit Bearer
//   /signiert  Suche nur mit einer im Browser berechneten Prüfsumme
//   /shop      offener Shop ohne Anmeldung, Bruttopreise
// Start: node tests/part_search/portale.mjs [Port]   Zugang: werkstatt / geheim#42

import http from 'node:http'
import crypto from 'node:crypto'

export const USER = 'werkstatt'
export const PASS = 'geheim#42'

const PARTS = [
    { id: 70011, nr: '1K0 615 301 AA', brand: 'VAG', name: 'Bremsscheibe vorne 312 mm', price: 45.2, uvp: 89.9, stock: 4 },
    { id: 70012, nr: '09.9772.11', brand: 'BREMBO', name: 'Bremsscheibe Brembo belüftet', price: 38.75, uvp: 71.5, stock: 0, cross: '1K0615301AA' },
    { id: 70013, nr: 'W 712/95', brand: 'MANN-FILTER', name: 'Ölfilter', price: 1234.56, uvp: 2000, stock: 12 },
]
const norm = s => String(s).toUpperCase().replace(/[^A-Z0-9]/g, '')
const find = q => PARTS.filter(p => norm(p.nr) === norm(q) || norm(p.cross || '-') === norm(q))
const sessions = new Map()
export const stats = { logins: 0, searches: 0 }
/** Alle Sitzungen verwerfen — stellt den Ablauf über Nacht nach */
export const expire = () => sessions.clear()

const read = req => new Promise(r => { let t = ''; req.on('data', c => { t += c }); req.on('end', () => r(t)) })
const cookie = (req, name) => new RegExp(`${name}=([^;]+)`).exec(req.headers.cookie || '')?.[1]
const sign = q => crypto.createHash('sha256').update(q + '|salz').digest('hex')
const de = n => n.toLocaleString('de-DE', { minimumFractionDigits: 2, maximumFractionDigits: 2 })

const loginForm = (action, extra = '') => `<form method="post" action="${action}">${extra}
    <input name="login" placeholder="Benutzername"><input name="haslo" type="password"><button type="submit">Anmelden</button></form>`
const page = body => `<!doctype html><html><head><meta charset="utf-8"><title>Portal</title></head><body>
    <div id="cookie-banner"><p>Cookies</p><button onclick="this.parentNode.remove()">Alle akzeptieren</button></div>${body}</body></html>`

let delay = 0
export const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://x')
    const path = url.pathname
    if (delay && path !== '/steuerung') await new Promise(r => setTimeout(r, delay))
    const send = (status, body, headers = {}) => {
        const json = typeof body !== 'string'
        res.writeHead(status, { 'content-type': json ? 'application/json' : 'text/html; charset=utf-8', ...headers })
        res.end(json ? JSON.stringify(body) : body)
    }
    const redirect = (to, headers = {}) => send(302, '', { location: to, ...headers })
    const body = req.method === 'POST' ? await read(req) : ''

    // ── /formular ──
    if (path === '/formular/') {
        if (sessions.get(cookie(req, 'sid')) === 'in') {
            return send(200, page(`<header><input type="search" name="phrase" placeholder="Szukaj: numer części"></header><div id="out"></div><script>
                document.querySelector('[name=phrase]').addEventListener('keydown', async e => {
                    if (e.key !== 'Enter') return
                    const list = await (await fetch('/formular/api/search?phrase=' + encodeURIComponent(e.target.value) + '&_=' + Date.now())).json()
                    const ids = list.data.items.map(i => i.productId)
                    const prices = ids.length ? await (await fetch('/formular/api/prices', { method: 'POST', headers: { 'content-type': 'application/json', 'x-requested-with': 'XMLHttpRequest' }, body: JSON.stringify({ ids }) })).json() : []
                    document.querySelector('#out').textContent = JSON.stringify(prices)
                })</script>`))
        }
        const sid = crypto.randomUUID(); const csrf = crypto.randomBytes(16).toString('hex')
        sessions.set(sid, csrf)
        return send(200, page(loginForm('/formular/login', `<input type="hidden" name="_csrf" value="${csrf}">`)), { 'set-cookie': `sid=${sid}; Path=/formular; HttpOnly` })
    }
    if (path === '/formular/login') {
        const form = new URLSearchParams(body); const sid = cookie(req, 'sid')
        stats.logins++
        if (!sid || form.get('_csrf') !== sessions.get(sid)) return send(419, page('CSRF'))
        if (form.get('login') === USER && form.get('haslo') === PASS) sessions.set(sid, 'in')
        return redirect('/formular/')
    }
    if (path.startsWith('/formular/api/')) {
        if (sessions.get(cookie(req, 'sid')) !== 'in') return send(401, { error: 'login' })
        stats.searches++
        if (path.endsWith('search')) return send(200, { data: { total: 2, items: find(url.searchParams.get('phrase')).map(p => ({ productId: p.id, indeks: p.nr, producent: { nazwa: p.brand }, nazwa: p.name })) } })
        return send(200, JSON.parse(body).ids.map(id => PARTS.find(p => p.id === id)).map(p => ({ productId: p.id, cenaNetto: p.price * 4, waluta: 'PLN', stany: [{ magazyn: 'A', stan: p.stock }, { magazyn: 'B', stan: p.stock ? 2 : 0 }] })))
    }

    // ── /html ──
    if (path === '/html/login' && req.method === 'POST') {
        const form = new URLSearchParams(body); stats.logins++
        if (form.get('login') !== USER || form.get('haslo') !== PASS) return send(200, page('<p class="error">Falsch</p>' + loginForm('/html/login')))
        const sid = crypto.randomUUID(); sessions.set(sid, 'in')
        return redirect('/html/suche', { 'set-cookie': `hsid=${sid}; Path=/html` })
    }
    if (path.startsWith('/html/')) {
        if (sessions.get(cookie(req, 'hsid')) !== 'in') return send(200, page(loginForm('/html/login')))
        const q = url.searchParams.get('artikelnummer'); if (q) stats.searches++
        const rows = q ? find(q).map((p, i) => `<tr class="treffer ${i % 2 ? 'odd' : 'even'}"><td><a href="/html/artikel/${p.id}">${p.name}</a></td><td class="artnr">${p.nr}</td>
            <td class="hersteller">${p.brand}</td><td class="uvp">${de(p.uvp)} €</td><td class="ek-preis"><b>${de(p.price)}</b> €</td><td><span title="Bestand">${p.stock ? 'sofort lieferbar' : 'nicht lieferbar'}</span></td></tr>`).join('') : ''
        return send(200, page(`<form action="/html/suche"><input name="artikelnummer" placeholder="Artikelnummer suchen"><button>Suchen</button></form>
            ${q ? `<p>Ergebnis für ${q}</p><table id="liste"><tr><th>Bezeichnung</th></tr>${rows}</table>` : ''}`))
    }

    // ── /token ──
    if (path === '/token/') return send(200, page(`<div id="app">${loginForm('#')}</div><script>
        document.querySelector('form').addEventListener('submit', async e => { e.preventDefault()
            const r = await fetch('/token/auth', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ username: e.target.login.value, password: e.target.haslo.value }) })
            if (!r.ok) return
            const { accessToken } = await r.json()
            document.querySelector('#app').innerHTML = '<input id="q" aria-label="Search part number"><pre></pre>'
            document.querySelector('#q').onkeydown = async k => { if (k.key !== 'Enter') return
                const a = await fetch('/token/graph', { method: 'POST', headers: { 'content-type': 'application/json', authorization: 'Bearer ' + accessToken }, body: JSON.stringify({ filter: { articleNumber: k.target.value }, page: 1 }) })
                document.querySelector('pre').textContent = await a.text() } })</script>`))
    if (path === '/token/auth') {
        const form = JSON.parse(body); stats.logins++
        if (form.username !== USER || form.password !== PASS) return send(401, { message: 'invalid' })
        const token = 'ey' + crypto.randomBytes(40).toString('base64url'); sessions.set(token, 'in')
        return send(200, { accessToken: token, expiresIn: 3600 })
    }
    if (path === '/token/graph') {
        if (sessions.get((req.headers.authorization || '').slice(7)) !== 'in') return send(401, { message: 'expired' })
        stats.searches++
        return send(200, { articles: find(JSON.parse(body).filter.articleNumber).map(p => ({ articleNumber: p.nr, brandName: p.brand, description: p.name, prices: { listPrice: p.uvp, customerPriceNet: p.price }, availability: { inStock: p.stock > 0 }, currencyCode: 'EUR' })) })
    }

    // ── /signiert ──
    if (path === '/signiert/') return send(200, page(`<input type="search" placeholder="Teilenummer"><pre></pre><script>
        document.querySelector('input').onkeydown = async k => { if (k.key !== 'Enter') return
            const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(k.target.value + '|salz'))
            const sig = [...new Uint8Array(hash)].map(b => b.toString(16).padStart(2, '0')).join('')
            document.querySelector('pre').textContent = await (await fetch('/signiert/suche?q=' + encodeURIComponent(k.target.value) + '&sig=' + sig)).text() }</script>`))
    if (path === '/signiert/suche') {
        if (url.searchParams.get('sig') !== sign(url.searchParams.get('q'))) return send(400, { error: 'signature' })
        stats.searches++
        return send(200, { hits: find(url.searchParams.get('q')).map(p => ({ code: p.nr, brand: p.brand, title: p.name, price: p.price, currency: 'EUR', stock: p.stock })) })
    }

    // ── /shop ──
    if (path.startsWith('/shop/')) {
        const q = url.searchParams.get('q') || ''; if (q) stats.searches++
        return send(200, page(`<form action="/shop/"><input type="search" name="q" placeholder="Suche"></form>${find(q).map(p => `
            <div class="product-card"><h3><a href="/shop/p/${p.id}">${p.brand} ${p.name}</a></h3><span class="sku">Art.-Nr. ${p.nr}</span><span class="price">${de(p.uvp)} €</span><span class="stock">${p.stock ? 'Auf Lager' : 'Ausverkauft'}</span></div>`).join('')}`))
    }
    if (path === '/steuerung') { // nur für den Test
        if (url.searchParams.has('ablauf')) expire()
        if (url.searchParams.has('langsam')) delay = Number(url.searchParams.get('langsam'))
        return send(200, stats)
    }
    send(404, 'nicht gefunden')
})

if (process.argv[1] === new URL(import.meta.url).pathname) server.listen(Number(process.argv[2] || 18111), '127.0.0.1')
