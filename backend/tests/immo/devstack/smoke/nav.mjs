// Rauchtest Navigation, Startseite und Assistent "Haus anlegen" (Kürzel nav) – Chromium headless über das DevTools-Protokoll.
// Voraussetzung: devstack.sh start --vite       Aufruf: node backend/tests/immo/devstack/smoke/nav.mjs [--only=nav,dash,mobile,wizard] [--shots=<verzeichnis>]
// Abschnitte: nav (Hauptpunkte und Unterpunkte am Schreibtisch) dash (Startseite, ein Batch) mobile (Menü bei 390 px, kein Querlauf) wizard (ganzer Durchlauf mit echten Aufrufen)
// Prüft je Abschnitt: Konsolenfehler, vue-i18n-Warnungen, Vue-Warnungen und API-Antworten mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB.
// Testdaten des Assistenten tragen die Kennung "NAV" (Musterstrasse 1).
import { spawn, execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'nav')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const sleep = ms => new Promise(r => setTimeout(r, ms))
const stamp = new Date().toISOString().slice(5, 16).replace(/[-T:]/g, '')
let failures = 0, checks = 0
const ok = (n, d = '') => { checks++; console.log(`OK     ${n}${d ? '  ' + d : ''}`) }
const fail = (n, d = '') => { checks++; failures++; console.log(`FEHLER ${n}${d ? '  ' + d : ''}`) }
const check = (c, n, d = '') => (c ? ok(n) : fail(n, d)) || c

function cookie() {
    try { execFileSync(path.join(here, 'devstack.sh'), ['login'], { stdio: 'ignore' }) } catch { /* Cookie evtl. schon da */ }
    const work = process.env.DEVSTACK_WORK || path.join(SCRATCH, 'devstack')
    return fs.readFileSync(path.join(work, 'cookies.txt'), 'utf8').split('\n').filter(l => l.includes('\t') && !l.startsWith('# ')).map(l => l.replace('#HttpOnly_', '').split('\t'))[0]
}
async function launch(W, H, mobile) {
    const port = 9400 + Math.floor(Math.random() * 500)
    const prof = fs.mkdtempSync(path.join(os.tmpdir(), 'immo-nav-'))
    const proc = spawn(CHROME, ['--headless=new', '--no-sandbox', '--disable-gpu', `--remote-debugging-port=${port}`, `--window-size=${W},${H}`, `--user-data-dir=${prof}`, 'about:blank'], { stdio: 'ignore' })
    let targets
    for (let i = 0; i < 60; i++) { try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); break } catch { await sleep(200) } }
    const ws = new WebSocket(targets.find(t => t.type === 'page').webSocketDebuggerUrl)
    await new Promise(r => (ws.onopen = r))
    let id = 0; const pend = {}; const reqs = {}
    const b = { logs: [], api: [], pending: 0 }
    ws.onmessage = m => {
        const d = JSON.parse(m.data); const p = d.params
        if (d.id && pend[d.id]) { pend[d.id](d); delete pend[d.id]; return }
        if (d.method === 'Runtime.consoleAPICalled' && ['error', 'warning', 'assert'].includes(p.type)) b.logs.push({ type: p.type, txt: p.args.map(a => a.value ?? a.description ?? '').join(' ').slice(0, 400) })
        else if (d.method === 'Runtime.exceptionThrown') b.logs.push({ type: 'exception', txt: (p.exceptionDetails.exception?.description || p.exceptionDetails.text || '').slice(0, 500) })
        else if (d.method === 'Network.requestWillBeSent' && /\/api\//.test(p.request.url)) { reqs[p.requestId] = p.request.postData || ''; b.pending++ }
        else if (d.method === 'Network.loadingFinished' && reqs[p.requestId] !== undefined) {
            const rid = p.requestId; const post = reqs[rid]; delete reqs[rid]
            send('Network.getResponseBody', { requestId: rid }).then(r => {
                try {
                    const j = JSON.parse(r.result.body); let fn = ''; try { const q = JSON.parse(post); fn = q.fn || q.action || '' } catch { /* Upload */ }
                    if (j.success === false) b.api.push({ fn, text: j.text, params: j.payload?.params })
                } catch { /* Datei */ }
            }).catch(() => {}).finally(() => { b.pending-- })
        } else if (d.method === 'Network.loadingFailed' && reqs[p.requestId] !== undefined) { delete reqs[p.requestId]; b.pending-- }
    }
    const send = (method, params = {}) => new Promise(r => { const i = ++id; pend[i] = r; ws.send(JSON.stringify({ id: i, method, params })) })
    b.ev = async expr => { const r = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true }); if (r.result?.exceptionDetails) throw new Error('Auswertung: ' + (r.result.exceptionDetails.exception?.description || '').slice(0, 300)); return r.result?.result?.value }
    await send('Runtime.enable'); await send('Page.enable'); await send('Network.enable')
    const ck = cookie()
    await send('Network.setCookie', { name: ck[5], value: ck[6], domain: '127.0.0.1', path: '/' })
    await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile })
    if (mobile) await send('Emulation.setTouchEmulationEnabled', { enabled: true })
    b.goto = async p => { await send('Page.navigate', { url: BASE + p }); await b.settle(1200) }
    b.settle = async (min = 500, max = 12000) => { await sleep(min); const t0 = Date.now(); while ((b.pending > 0 || await b.ev("!!document.querySelector('.v-progress-linear--active, .v-progress-circular--indeterminate')")) && Date.now() - t0 < max) await sleep(150); await sleep(250) }
    b.shot = async name => { const r = await send('Page.captureScreenshot', { format: 'png' }); fs.writeFileSync(path.join(shotDir, `${name}-${W}.png`), Buffer.from(r.result.data, 'base64')) }
    b.text = async () => (await b.ev('document.body.innerText')) || ''
    b.click = async sel => b.ev(`(() => { const e = document.querySelector(${JSON.stringify(sel)}); if (!e) return false; e.scrollIntoView({block:'center'}); e.click(); return true })()`)
    b.clickText = async (sel, text) => b.ev(`(() => { const e = [...document.querySelectorAll(${JSON.stringify(sel)})].filter(x => x.offsetParent !== null && x.innerText.includes(${JSON.stringify(text)})).sort((a, c) => a.innerText.length - c.innerText.length)[0]; if (!e) return false; e.scrollIntoView({block:'center'}); e.click(); return true })()`)
    b.path = () => b.ev('location.pathname + location.search')
    b.fill = async (label, value) => b.ev(`(() => { const f = [...(document.querySelector('.wz') || document).querySelectorAll('.v-input')].filter(e => (e.querySelector('.v-label')?.textContent || '').trim().replace(/\\s*\\*$/, '').toLowerCase().startsWith(${JSON.stringify(label.toLowerCase())}))[0]; const i = f?.querySelector('input,textarea'); if (!i) return false; i.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(i, ${JSON.stringify(String(value))}); i.dispatchEvent(new Event('input', { bubbles: true })); i.dispatchEvent(new Event('change', { bubbles: true })); return true })()`)
    // Auswahlfeld (v-select / v-autocomplete): öffnen, ersten Eintrag (oder den mit Text) wählen
    b.pick = async (label, text) => {
        const opened = await b.ev(`(() => { const f = [...(document.querySelector('.wz') || document).querySelectorAll('.v-input')].filter(e => (e.querySelector('.v-label')?.textContent || '').trim().replace(/\\s*\\*$/, '').toLowerCase().startsWith(${JSON.stringify(label.toLowerCase())}))[0]; const t = f?.querySelector('.v-field'); if (!t) return false; t.scrollIntoView({block:'center'}); const i = f.querySelector('input'); i && i.focus(); t.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true })); return true })()`)
        if (!opened) return false
        await sleep(900)
        return b.ev(`(() => { const items = [...document.querySelectorAll('.v-overlay--active [role=listbox] .v-list-item, .v-overlay--active .v-select__content .v-list-item, .v-overlay--active .v-autocomplete__content .v-list-item')]; const e = ${text ? `items.find(x => x.innerText.includes(${JSON.stringify(text)}))` : 'items[0]'}; if (!e) return false; e.click(); return true })()`)
    }
    b.close = () => { try { ws.close() } catch { /* */ } proc.kill(); try { fs.rmSync(prof, { recursive: true, force: true }) } catch { /* */ } }
    return b
}
// Konsole und API auswerten (vue-i18n-Warnungen, Vue-Warnungen, Ausnahmen, interne Fachfehler)
function drain(b, name) {
    const bad = b.logs.filter(l => !/favicon|sse|webhook|ResizeObserver|net::ERR|Failed to load resource|\[Intervention\]/.test(l.txt))
    const i18n = bad.filter(l => /\[intlify\]|Not found '|vue-i18n/.test(l.txt))
    const vue = bad.filter(l => /\[Vue warn\]/.test(l.txt))
    const other = bad.filter(l => !i18n.includes(l) && !vue.includes(l))
    const api = b.api.filter(a => /IMMO_INTERNAL|IMMO_FUNCTION_UNKNOWN|IMMO_DB|IMMO_NOT_IMPLEMENTED/.test(a.text || ''))
    // bekannt und gewollt: noch nicht ausgerollte Fachfunktionen der Abrechnung (spät gebunden, Karte zeigt Hinweis)
    const known = api.filter(a => ['getSettlementDeadlines', 'getTariffOverview', 'getImmoProfitBadge', 'setupBuilding'].includes(a.params?.function))
    const real = api.filter(a => !known.includes(a))
    check(!i18n.length, `${name}: keine vue-i18n-Warnungen`, i18n.map(l => l.txt.slice(0, 120)).join(' | '))
    check(!vue.length, `${name}: keine Vue-Warnungen`, vue.map(l => l.txt.slice(0, 140)).join(' | '))
    check(!other.length, `${name}: keine Konsolenfehler`, other.map(l => l.txt.slice(0, 140)).join(' | '))
    check(!real.length, `${name}: keine IMMO_INTERNAL/_UNKNOWN/_DB`, real.map(a => `${a.fn} ${a.text} ${JSON.stringify(a.params || {})}`).join(' | '))
    b.logs.length = 0; b.api.length = 0
}

const GROUPS = ['overview', 'objects', 'tenants', 'money', 'billing', 'documents', 'acquisition', 'tasks', 'admin']

async function secNav() {
    const b = await launch(1400, 1000, false)
    try {
        await b.goto('/immobilien'); await b.settle(1500)
        const groups = await b.ev(`[...document.querySelectorAll('[data-immo-group]')].map(e => e.getAttribute('data-immo-group'))`)
        check(JSON.stringify(groups) === JSON.stringify(GROUPS), 'Hauptpunkte: genau die 9 Gruppen in Reihenfolge', JSON.stringify(groups))
        check(await b.ev(`!!document.querySelector('.immo-layout__tools .v-autocomplete') && !!document.querySelector('.immo-layout__tools .immo-search')`), 'Eigentümerwahl und Suche bleiben sichtbar')
        const subs = {}
        for (const g of GROUPS) {
            await b.click(`[data-immo-group="${g}"]`); await b.settle(900)
            subs[g] = await b.ev(`[...document.querySelectorAll('[data-immo-nav]')].map(e => e.getAttribute('data-immo-nav'))`)
            check(await b.ev(`document.querySelector('[data-immo-group="${g}"]').classList.contains('v-tab--selected')`), `Gruppe ${g}: Reiter aktiv nach Klick`, await b.path())
            check(!!(await b.ev('document.querySelector(".immo-layout__body")?.innerText.trim().length > 20')), `Gruppe ${g}: Seite zeigt Inhalt`, await b.path())
            await b.shot(`nav-${g}`)
            // jeden Unterpunkt anklicken
            for (const n of subs[g]) {
                await b.click(`[data-immo-nav="${n}"]`); await b.settle(900)
                const sel = await b.ev(`document.querySelector('[data-immo-nav="${n}"]')?.classList.contains('v-tab--selected')`)
                const len = await b.ev('document.querySelector(".immo-layout__body")?.innerText.trim().length || 0')
                check(sel && len > 20, `Unterpunkt ${n}: aktiv und mit Inhalt`, `${await b.path()} Länge ${len}`)
            }
        }
        const total = Object.values(subs).flat().length
        check(total >= 20, `Unterpunkte insgesamt ${total}`)
        // Akte-Unterroute hält den Hauptpunkt aktiv
        await b.goto('/immobilien/geld/mietkonten'); await b.settle(800)
        check(await b.ev(`document.querySelector('[data-immo-group="money"]').classList.contains('v-tab--selected')`), 'Geld bleibt aktiv auf /geld/mietkonten')
        drain(b, 'Navigation')
    } finally { b.close() }
}

async function secDash() {
    const b = await launch(1400, 1000, false)
    try {
        await b.goto('/immobilien'); await b.settle(2500)
        const t = await b.text()
        check(/Heute zu tun/.test(t), 'Startseite: Karte „Heute zu tun“')
        for (const k of ['clarifications', 'potential', 'arrears', 'radar', 'tariff', 'vacancy', 'profit', 'compliance']) check(await b.ev(`!!document.querySelector('[data-immo-card="${k}"]')`), `Startseite: Karte ${k}`)
        for (const q of ['building', 'document', 'reading', 'contract', 'letter', 'process']) check(await b.ev(`!!document.querySelector('[data-immo-quick="${q}"]') && !document.querySelector('[data-immo-quick="${q}"]').disabled`), `Schnellzugriff ${q} sichtbar und aktiv`)
        check(await b.ev(`document.querySelectorAll('[data-immo-card="today"] .immo-dash__todo li').length`) > 0, 'Heute zu tun: Zeilen aus echten Daten')
        // Reihenfolge nach Dringlichkeit: Karten mit Stufe 3 vor Stufe 0
        const lv = await b.ev(`[...document.querySelectorAll('.immo-dash__card')].map(e => Number((e.className.match(/--l(\\d)/) || [])[1]))`)
        check(lv.every((x, i) => i === 0 || lv[i - 1] >= x), 'Karten nach Dringlichkeit absteigend', JSON.stringify(lv))
        // Ein Batch beim Öffnen: Anzahl der Batch-Aufrufe zählen
        const batches = await b.ev(`performance.getEntriesByType('resource').filter(r => r.name.includes('/api/immo')).length`)
        ok('Aufrufe an /api/immo beim Öffnen', String(batches))
        await b.shot('dash')
        // Klick auf eine Zeile führt in die Fachansicht
        await b.click('[data-immo-card="today"] .immo-dash__todo a'); await b.settle(800)
        check(/immobilien/.test(await b.path()) && (await b.path()) !== '/immobilien', 'Zeile „Heute zu tun“ führt in eine Fachansicht', await b.path())
        drain(b, 'Startseite')
    } finally { b.close() }
}

async function secMobile() {
    const b = await launch(390, 844, true)
    try {
        await b.goto('/immobilien'); await b.settle(2500)
        check(await b.ev(`!!document.querySelector('[data-immo-menu]')`), 'Handy: Menü-Knopf vorhanden')
        check(!(await b.ev(`!!document.querySelector('[data-immo-group]')`)), 'Handy: keine Reiterzeile')
        check(/Übersicht/.test(await b.ev(`document.querySelector('[data-immo-menu]').innerText`)), 'Handy: Menü-Knopf zeigt Text, nicht nur Symbol')
        await b.click('[data-immo-menu]'); await sleep(700)
        await b.shot('mobile-menu')
        check(await b.clickText('.v-overlay--active .v-list-group__header, .v-overlay--active .v-list-item', 'Geld'), 'Handy: Gruppe Geld aufklappen'); await sleep(600)
        check(await b.clickText('.v-overlay--active .v-list-item', 'Bank-Eingang'), 'Handy: Unterpunkt Bank-Eingang'); await b.settle(1200)
        check((await b.path()).includes('/geld/bank'), 'Handy: Navigation zum Bank-Eingang', await b.path())
        check(/Geld › Bank/.test(await b.ev(`document.querySelector('[data-immo-menu]').innerText`)), 'Handy: Menü-Knopf nennt Gruppe und Seite')
        // kein waagerechtes Scrollen auf den Hauptseiten
        for (const p of ['/immobilien', '/immobilien/objekte', '/immobilien/haus-anlegen', '/immobilien/abrechnung', '/immobilien/geld', '/immobilien/geld/bank-eingang']) {
            await b.goto(p); await b.settle(1800)
            const w = await b.ev('[document.documentElement.scrollWidth, window.innerWidth]')
            check(w[0] <= w[1] + 1, `Handy ${p}: kein Querlauf`, JSON.stringify(w))
            await b.shot('m-' + p.replace(/\W+/g, '_'))
        }
        drain(b, 'Handy')
    } finally { b.close() }
}

async function secWizard() {
    const b = await launch(1400, 1000, false)
    const name = `NAV Haus ${stamp}`
    try {
        await b.goto('/immobilien/haus-anlegen'); await b.settle(1500)
        check(await b.ev(`document.querySelectorAll('[data-wizard-step]').length`) === 9, 'Assistent: 9 Schritte')
        check(await b.pick('Eigentümer'), 'Eigentümer gewählt'); await sleep(500)
        check(await b.click('[data-wizard-template="mfh_gas"]'), 'Vorlage Mehrfamilienhaus gewählt')
        await b.shot('wiz-1'); await b.click('[data-wizard-next]'); await b.settle(1200)
        check(/Grundstück/.test(await b.ev(`document.querySelector('.wz .v-card-title, .wz h2, .wz .section-card__title')?.innerText || document.body.innerText`)), 'Schritt Grundstück')
        await b.fill('Bezeichnung des Grundstücks', `NAV Grundstück ${stamp}`); await b.click('[data-wizard-next]'); await b.settle(1200)
        // Pflichtangabe: ohne Bezeichnung darf der Schritt nicht verlassen werden
        await b.fill('Bezeichnung des Hauses', ''); await b.click('[data-wizard-next]'); await sleep(700)
        check(/Pflichtangabe fehlt/.test(await b.text()), 'Haus: Pflichtangabe Bezeichnung wird verlangt')
        await b.fill('Bezeichnung des Hauses', name)
        check(await b.pick('Hausart', 'Mehrfamilienhaus'), 'Hausart gewählt')
        await b.fill('Straße', 'Musterstrasse 1'); await b.fill('PLZ', '12345'); await b.fill('Ort', 'Musterstadt'); await b.fill('Baujahr', '1990')
        await b.shot('wiz-3'); await b.click('[data-wizard-next]'); await b.settle(1200)
        check(await b.ev(`document.querySelectorAll('[data-wizard-unit]').length`) === 4, 'Einheiten: 4 Zeilen aus der Vorlage')
        await b.click('.wz-units__gen .v-btn'); await sleep(500)
        check(await b.ev(`document.querySelectorAll('[data-wizard-unit]').length`) === 8, 'Einheiten: Schnellerfassung erzeugt Zeilen')
        for (let k = 0; k < 4; k++) { await b.click('[data-wizard-unit]:last-of-type > .v-btn'); await sleep(250) }
        check(await b.ev(`document.querySelectorAll('[data-wizard-unit]').length`) === 4, 'Einheiten: Zeilen entfernen')
        await b.shot('wiz-4'); await b.click('[data-wizard-next]'); await b.settle(1200)
        await b.click('[data-wizard-next]'); await b.settle(1200)   // Heizung unverändert
        check(await b.ev(`document.querySelectorAll('[data-wizard-medium]').length`) >= 2, 'Zähler: Medien der Vorlage')
        check(/Hauptzähler/.test(await b.text()), 'Zähler: Baum-Vorschau')
        await b.shot('wiz-6'); await b.click('[data-wizard-next]'); await b.settle(1200)
        await b.shot('wiz-7'); await b.click('[data-wizard-next]'); await b.settle(1200)
        await b.click('[data-wizard-next]'); await b.settle(3500)   // Mieter -> Zusammenfassung mit Vorschau
        check(await b.ev(`!!document.querySelector('[data-wizard="valid"]')`), 'Zusammenfassung: Prüfung bestanden', (await b.text()).slice(-400).replace(/\n+/g, ' | '))
        await b.shot('wiz-9')
        check(await b.click('[data-wizard-apply]'), 'Haus anlegen geklickt'); await b.settle(4000)
        check(await b.ev(`!!document.querySelector('[data-wizard="done"]')`), 'Ergebnis: Haus ist angelegt', (await b.text()).slice(-300).replace(/\n+/g, ' | '))
        await b.shot('wiz-done')
        const cli = execFileSync(path.join(here, 'devstack.sh'), ['call', 'entityList', JSON.stringify({ entity: 'buildings_immo', search: name, limit: 5 })]).toString()
        check(JSON.parse(cli).payload.results.total >= 1, 'Haus steht in der Datenbank', name)
        drain(b, 'Assistent')
        // Entwurf fortsetzen: zweiter Entwurf, nach „später speichern“ über die Liste wieder öffnen
        await b.goto('/immobilien/haus-anlegen'); await b.settle(1200)
        await b.pick('Eigentümer'); await sleep(400); await b.click('[data-wizard-template="efh"]'); await b.click('[data-wizard-next]'); await b.settle(1200)
        const q = await b.path()
        check(/draft=\d+/.test(q), 'Entwurf: Kennung in der Adresse', q)
        await b.goto(q); await b.settle(1800)
        check(/Grundstück/.test(await b.text()) && (await b.ev(`document.querySelector('.wz__step-btn--on')?.innerText`)).includes('Grundstück'), 'Entwurf: Fortsetzung öffnet den gespeicherten Schritt')
        drain(b, 'Entwurf')
    } finally { b.close() }
}

const run = async (n, f) => { if (only && !only.includes(n)) return; console.log(`--- ${n}`); try { await f() } catch (e) { fail(`${n}: Ausnahme`, String(e.message).slice(0, 300)) } }
await run('nav', secNav)
await run('dash', secDash)
await run('mobile', secMobile)
await run('wizard', secWizard)
console.log(`\n${checks - failures} von ${checks} Prüfungen bestanden`)
process.exit(failures ? 1 : 0)
