// Rauchtest der Oberfläche der Erweiterung immo – ohne Bildschirm (Chromium headless über das DevTools-Protokoll, nur Node-Bordmittel).
//
// Voraussetzung: Entwicklungs-Umgebung läuft:  backend/tests/immo/devstack/devstack.sh start --vite
// Aufruf:        node backend/tests/immo/devstack/ui_smoke.mjs [--only=abschnitt,abschnitt] [--keep] [--shots=<verzeichnis>]
// Abschnitte:    boot dashboard tree routes explorer crud process clarification compliance lang mobile nav areas
//                nav   = smoke/nav.mjs (Navigation, Startseite, Handy-Menü, Assistent "Haus anlegen"); areas = alle smoke/<bereich>.mjs nacheinander, ohne realview.mjs (braucht die Echtdaten-Kopie) (lang, nur mit --only=areas oder --all)
// Ausgang:       0 = alles sauber, 1 = mindestens ein Fehler (Zeilen "FEHLER ...")
// Prüft in jedem Abschnitt zusätzlich: Konsolenfehler, unbehandelte Ablehnungen/Ausnahmen, vue-i18n-Warnungen (fehlende
// Schlüssel), Vue-Warnungen und Antworten der API mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_NOT_IMPLEMENTED.
// Legt Testdaten mit Kennung "Rauchtest <Zeit>" in oserp_immo_dev an und räumt sie am Ende auf (außer mit --keep).
import { spawn, execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const root = path.resolve(here, '../../../..')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const keep = !!args.keep
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'ui')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const stamp = 'Rauchtest ' + new Date().toISOString().slice(5, 16).replace('T', ' ')
const sleep = ms => new Promise(r => setTimeout(r, ms))
const mergeDeep = (a, b) => { for (const [k, v] of Object.entries(b)) a[k] = v && typeof v === 'object' && a[k] && typeof a[k] === 'object' ? mergeDeep(a[k], v) : v; return a }
// alle Sprachdateien des Moduls (locales/ und views/**/locales/) tief zusammengeführt, wie src/i18n/index.js
const localeFiles = (d, l) => fs.readdirSync(d, { withFileTypes: true }).flatMap(e => e.isDirectory() ? (e.name === 'locales' ? (fs.existsSync(path.join(d, e.name, l + '.json')) ? [path.join(d, e.name, l + '.json')] : []) : localeFiles(path.join(d, e.name), l)) : [])
const loc = l => localeFiles(path.join(root, 'src/features/immo'), l).reduce((acc, f) => mergeDeep(acc, JSON.parse(fs.readFileSync(f, 'utf8'))), {})
const flat = (o, p = '', out = {}) => { for (const [k, v] of Object.entries(o)) { const kk = p ? p + '.' + k : k; if (v && typeof v === 'object') flat(v, kk, out); else out[kk] = v } return out }
const TXT = { de: flat(loc('de')), en: flat(loc('en')), pl: flat(loc('pl')) }
let LANG = 'de'
const T = k => TXT[LANG][k] ?? TXT.de[k] ?? k

let failures = 0, checks = 0
const report = []
function ok(name, detail = '') { checks++; console.log(`OK     ${name}${detail ? '  ' + detail : ''}`) }
function fail_(name, detail = '') { checks++; failures++; report.push(name); console.log(`FEHLER ${name}${detail ? '  ' + detail : ''}`) }
const check_ = (cond, name, detail = '') => (cond ? ok(name) : fail_(name, detail)) || cond
const fail = fail_
const check = check_

// ---------------------------------------------------------------------------------------------------------------
// Browser
// ---------------------------------------------------------------------------------------------------------------
function cookieFromDevstack() {
    try { execFileSync(path.join(here, 'devstack.sh'), ['login'], { stdio: 'ignore' }) } catch { /* Cookie evtl. schon da */ }
    const work = process.env.DEVSTACK_WORK || path.join(SCRATCH, 'devstack')
    const lines = fs.readFileSync(path.join(work, 'cookies.txt'), 'utf8').split('\n').filter(l => l.includes('\t') && !l.startsWith('# ')).map(l => l.replace('#HttpOnly_', '').split('\t'))
    return lines[0]
}

async function launch({ W = 1400, H = 1000, mobile = false } = {}) {
    const port = 9400 + Math.floor(Math.random() * 500)
    const prof = fs.mkdtempSync(path.join(os.tmpdir(), 'immo-smoke-'))
    const proc = spawn(CHROME, ['--headless=new', '--no-sandbox', '--disable-gpu', `--remote-debugging-port=${port}`, `--window-size=${W},${H}`, `--user-data-dir=${prof}`, 'about:blank'], { stdio: 'ignore' })
    let targets
    for (let i = 0; i < 60; i++) { try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); break } catch { await sleep(200) } }
    const page = targets.find(t => t.type === 'page')
    const ws = new WebSocket(page.webSocketDebuggerUrl)
    await new Promise(r => (ws.onopen = r))
    let id = 0; const pend = {}
    const b = { logs: [], api: [], pending: 0, W, H, mobile, proc, prof }
    const reqs = {}
    ws.onmessage = m => {
        const d = JSON.parse(m.data)
        if (d.id && pend[d.id]) { pend[d.id](d); delete pend[d.id]; return }
        const p = d.params
        if (d.method === 'Runtime.consoleAPICalled' && ['error', 'warning', 'assert'].includes(p.type)) {
            const txt = p.args.map(a => a.value ?? a.description ?? '').join(' ').slice(0, 400)
            b.logs.push({ type: p.type, txt })
        } else if (d.method === 'Runtime.exceptionThrown') {
            b.logs.push({ type: 'exception', txt: (p.exceptionDetails.exception?.description || p.exceptionDetails.text || '').slice(0, 500) })
        } else if (d.method === 'Log.entryAdded' && p.entry.level === 'error' && !/favicon|sse|webhook|\/api\/.*401|net::ERR_ABORTED/.test(p.entry.text + (p.entry.url || ''))) {
            b.logs.push({ type: 'log', txt: (p.entry.text + ' ' + (p.entry.url || '')).slice(0, 300) })
        } else if (d.method === 'Network.requestWillBeSent' && /\/api\//.test(p.request.url)) {
            reqs[p.requestId] = p.request.postData || ''; b.pending++
        } else if (d.method === 'Network.loadingFinished' && reqs[p.requestId] !== undefined) {
            const rid = p.requestId; const post = reqs[rid]; delete reqs[rid]
            send('Network.getResponseBody', { requestId: rid }).then(r => {
                try {
                    const j = JSON.parse(r.result.body)
                    let fn = ''; try { fn = JSON.parse(post).fn || JSON.parse(post).action || '' } catch { /* Upload */ }
                    if (j.success === false) b.api.push({ fn, text: j.text, msg: (j.payload?.message || '').slice(0, 160), params: j.payload?.params })
                } catch { /* kein JSON (Datei) */ }
            }).catch(() => {}).finally(() => { b.pending-- })
        } else if (d.method === 'Network.loadingFailed' && reqs[p.requestId] !== undefined) { delete reqs[p.requestId]; b.pending-- }
    }
    const send = (method, params = {}) => new Promise(r => { const i = ++id; pend[i] = r; ws.send(JSON.stringify({ id: i, method, params })) })
    b.send = send
    b.ev = async (expr) => {
        const r = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })
        if (r.result?.exceptionDetails) throw new Error('Auswertung: ' + (r.result.exceptionDetails.exception?.description || r.result.exceptionDetails.text).slice(0, 300))
        return r.result?.result?.value
    }
    await send('Runtime.enable'); await send('Page.enable'); await send('Network.enable'); await send('Log.enable')
    const ck = cookieFromDevstack()
    await send('Network.setCookie', { name: ck[5], value: ck[6], domain: '127.0.0.1', path: '/' })
    await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile })
    if (mobile) await send('Emulation.setTouchEmulationEnabled', { enabled: true })
    b.close = () => { try { ws.close() } catch { /* */ } proc.kill(); try { fs.rmSync(prof, { recursive: true, force: true }) } catch { /* */ } }
    return b
}

// ---------------------------------------------------------------------------------------------------------------
// Bedien-Bausteine
// ---------------------------------------------------------------------------------------------------------------
const PAGE_LIB = `
window.__s = {
  vis: e => !!(e && (e.offsetParent !== null || getComputedStyle(e).position === 'fixed') && e.getClientRects().length),
  scope() { const o = [...document.querySelectorAll('.v-overlay--active .v-overlay__content')].filter(x => x.querySelector('.v-card, .v-form, form') || x.classList.contains('v-dialog')); return o.length ? o[o.length - 1] : document.querySelector('.immo-layout__body') || document.body },
  rectOf(e) { e.scrollIntoView({ block: 'center', inline: 'center' }); const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2, w: r.width, h: r.height } },
  field(label, scope) {
    const norm = s => s.replace(/\\s*\\*\\s*$/, '').trim().toLowerCase()
    const sc = scope || this.scope()
    const els = [...sc.querySelectorAll('.v-input')].filter(e => this.vis(e) || e.closest('.v-overlay'))
    const hit = els.filter(e => { const l = e.querySelector('.v-label'); return l && norm(l.textContent).includes(norm(label)) })
    hit.sort((a, b) => a.textContent.length - b.textContent.length)
    return hit[0] || null
  },
  fill(label, value) {
    const f = this.field(label); if (!f) return 'KEIN FELD ' + label
    const inp = f.querySelector('input:not([type=checkbox]),textarea'); if (!inp) return 'KEIN INPUT ' + label
    inp.focus()
    const proto = inp.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype
    Object.getOwnPropertyDescriptor(proto, 'value').set.call(inp, value)
    inp.dispatchEvent(new Event('input', { bubbles: true })); inp.dispatchEvent(new Event('change', { bubbles: true }))
    return 'ok'
  },
  btn(text) {
    const sc = this.scope()
    const els = [...sc.querySelectorAll('button,a,[role=tab],.v-btn,.v-list-item,.v-chip,summary,label')].filter(e => this.vis(e) && (e.innerText || e.getAttribute('aria-label') || '').trim().toLowerCase().includes(text.toLowerCase()))
    els.sort((a, b) => (a.innerText || '').length - (b.innerText || '').length)
    return els[0] || null
  },
}`

async function setup(b) {
    await b.send('Page.addScriptToEvaluateOnNewDocument', { source: PAGE_LIB })
    const mouse = async (x, y) => { await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y }); await b.send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', clickCount: 1 }); await b.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', clickCount: 1 }) }
    b.settle = async (min = 350, max = 9000) => {
        const t0 = Date.now(); await sleep(min)
        let quiet = 0
        while (Date.now() - t0 < max) { if (b.pending === 0) { quiet++; if (quiet >= 3) break } else quiet = 0; await sleep(120) }
        await sleep(120)
    }
    b.waitFor = async (expr, timeout = 8000) => { const t0 = Date.now(); while (Date.now() - t0 < timeout) { try { if (await b.ev(expr)) return true } catch { /* Seite lädt */ } await sleep(150) } return false }
    b.goto = async (p) => { await b.send('Page.navigate', { url: BASE + p }); await sleep(600); await b.waitFor('!!document.querySelector("#app")?.__vue_app__ && !!document.querySelector("main")', 25000); await b.settle(500, 15000) }
    b.push = async (loc_) => {
        const r = await b.ev(`(async()=>{const app=document.querySelector('#app').__vue_app__; const router=app.config.globalProperties.$router; try{ const f=await router.push(${JSON.stringify(loc_)}); return router.currentRoute.value.fullPath + (f?' FAILURE '+f.type:'') }catch(e){return 'ERR '+e.message}})()`)
        await b.settle(); return r
    }
    b.route = () => b.ev(`(()=>{const r=document.querySelector('#app').__vue_app__.config.globalProperties.$router.currentRoute.value; return {name:r.name,path:r.path,matched:r.matched.length}})()`)
    b.click = async (text, { real = true } = {}) => {
        const rc = await b.ev(`(()=>{const e=window.__s.btn(${JSON.stringify(text)}); return e?window.__s.rectOf(e):null})()`)
        if (!rc) return false
        if (real) await mouse(rc.x, rc.y); else await b.ev(`window.__s.btn(${JSON.stringify(text)}).click()`)
        await b.settle(250); return true
    }
    b.clickSel = async (sel) => {
        const rc = await b.ev(`(()=>{const e=[...document.querySelectorAll(${JSON.stringify(sel)})].find(window.__s.vis); return e?window.__s.rectOf(e):null})()`)
        if (!rc) return false
        await mouse(rc.x, rc.y); await b.settle(250); return true
    }
    b.fill = async (label, v) => { const r = await b.ev(`window.__s.fill(${JSON.stringify(label)},${JSON.stringify(v)})`); await sleep(120); return r === 'ok' ? true : r }
    // Auswahlfeld (Katalog/Verweis): öffnen, optional Suchtext tippen, Eintrag wählen
    b.pick = async (label, option = null, search = null) => {
        const rc = await b.ev(`(()=>{const f=window.__s.field(${JSON.stringify(label)}); if(!f) return null; const x=f.querySelector('.v-field')||f; return window.__s.rectOf(x)})()`)
        if (!rc) return 'KEIN FELD ' + label
        await mouse(rc.x, rc.y); await sleep(250)
        if (search) { await b.ev(`(()=>{const f=window.__s.field(${JSON.stringify(label)}); const i=f.querySelector('input'); i.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,${JSON.stringify(search)}); i.dispatchEvent(new Event('input',{bubbles:true}))})()`); await b.settle(500) }
        const have = await b.waitFor(`document.querySelectorAll('.v-overlay--active .v-list-item').length>0`, 6000)
        if (!have) return 'KEINE OPTIONEN ' + label
        await sleep(450)
        const item = await b.ev(`(()=>{const l=[...document.querySelectorAll('.v-overlay--active .v-list-item')].filter(window.__s.vis); const o=${JSON.stringify(option)}; const e=o?l.find(x=>x.innerText.toLowerCase().includes(o.toLowerCase())):l[0]; return e?window.__s.rectOf(e):null})()`)
        if (!item) return 'OPTION FEHLT ' + option
        await mouse(item.x, item.y); await sleep(250)
        if (await b.ev(`!![...document.querySelectorAll('.v-overlay--active .v-list')].find(window.__s.vis)`)) { await b.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 }); await b.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 }) }
        await sleep(300); return true
    }
    b.text = (sel = '.immo-layout__body', n = 3000) => b.ev(`(document.querySelector(${JSON.stringify(sel)})||document.body).innerText.slice(0,${n})`)
    b.scopeText = (n = 2500) => b.ev(`window.__s.scope().innerText.slice(0,${n})`)
    b.shot = async (name) => { const s = await b.send('Page.captureScreenshot', { format: 'png' }); fs.writeFileSync(path.join(shotDir, `smoke-${b.mobile ? 'm-' : ''}${name}.png`), Buffer.from(s.result.data, 'base64')) }
    b.dialogOpen = () => b.ev(`!![...document.querySelectorAll('.v-overlay--active .v-overlay__content')].find(x=>x.querySelector('.v-card'))`)
    b.closeDialogs = async () => { for (let i = 0; i < 4 && await b.dialogOpen(); i++) { await b.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 }); await b.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 }); await sleep(300) } }
    // API vom Browser aus (mit Sitzung)
    b.api_call = (fn, payload = {}) => b.ev(`fetch('/api/immo/',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({action:'immoCall',fn:${JSON.stringify(fn)},payload:${JSON.stringify(payload)}})}).then(r=>r.json())`)
    b.overflow = () => b.ev(`(()=>{const d=document.documentElement; const w=d.clientWidth; const bad=[...document.querySelectorAll('.immo-layout__body *')].filter(e=>{const r=e.getBoundingClientRect(); return r.width>0 && r.right>w+2 && !e.closest('.v-overlay, .v-table, .v-data-table, .v-slide-group, .v-tabs, [style*="overflow"], .immo-scroll, pre')}).slice(0,3).map(e=>e.tagName+'.'+String(e.className).slice(0,50)); return {sw:d.scrollWidth,cw:w,bad}})()`)
}

// Protokolle auswerten ----------------------------------------------------------------------------------------
const IGNORE_LOG = [/Download the Vue Devtools/i, /\[vite\]/i, /SharedWorker/i, /sse/i, /favicon/i, /Failed to load resource.*(401|404).*\/(sse|webhook)/i]
function drain(b, name, { allowApi = [] } = {}) {
    const logs = b.logs.splice(0).filter(l => !IGNORE_LOG.some(r => r.test(l.txt)))
    const api = b.api.splice(0)
    const i18n = logs.filter(l => /intlify|Not found '|key '.*' in '.*' locale|Fall back to/i.test(l.txt))
    const vue = logs.filter(l => /\[Vue warn\]/.test(l.txt))
    const other = logs.filter(l => !i18n.includes(l) && !vue.includes(l))
    if (i18n.length) fail(`${name}: fehlende i18n-Schlüssel`, [...new Set(i18n.map(l => l.txt.slice(0, 150)))].slice(0, 6).join(' | '))
    if (vue.length) fail(`${name}: Vue-Warnungen`, [...new Set(vue.map(l => l.txt.slice(0, 200)))].slice(0, 4).join(' | '))
    if (other.length) fail(`${name}: Konsole/Ausnahmen`, [...new Set(other.map(l => `${l.type}: ${l.txt.slice(0, 200)}`))].slice(0, 5).join(' | '))
    // gewollt: die Startseite probiert noch nicht ausgerollte Fachfunktionen der Abrechnung im Sammelaufruf und nimmt sie danach heraus
    const LATE = ['getSettlementDeadlines', 'getTariffOverview', 'getImmoProfitBadge', 'setupBuilding']
    const bad = api.filter(a => /IMMO_(INTERNAL|FUNCTION_UNKNOWN|NOT_IMPLEMENTED|BAD_REQUEST|SCHEMA_MISSING|DB)/.test(a.text || '') && !allowApi.includes(a.fn) && !(a.text === 'IMMO_FUNCTION_UNKNOWN' && LATE.includes(a.params?.function)))
    if (bad.length) fail(`${name}: API-Fehler`, [...new Set(bad.map(a => `${a.fn}=${a.text}`))].slice(0, 8).join(' | '))
    if (!i18n.length && !vue.length && !other.length && !bad.length) ok(`${name}: Konsole und API sauber`)
    return { logs, api }
}

// ---------------------------------------------------------------------------------------------------------------
// Abschnitte
// ---------------------------------------------------------------------------------------------------------------
const made = [] // { entity, id } zum Aufräumen
const ctx = {}

const S = {}

S.boot = async b => {
    await b.goto('/')
    const r = await b.route(); // Startseite des ERP
    ok('Anmeldung über Cookie, Startseite geladen', r.path)
    const mod = await b.ev(`(()=>{const s=document.querySelector('#app').__vue_app__.config.globalProperties.$pinia; return true})()`)
    const nav = await b.push({ name: 'immo' })
    check(/immobilien/.test(nav), 'Modul „Immobilien“ über Routennamen erreichbar', nav)
    const txt = await b.text('.immo-layout__body', 400)
    check(txt.length > 20, 'Modulrahmen zeigt Inhalt')
    await b.shot('01-start')
    drain(b, 'boot')
}

S.dashboard = async b => {
    await b.push({ name: 'immo' }); await b.settle(800)
    const t = await b.text('.immo-layout__body', 4000)
    check(!/undefined|\[object|NaN|null/.test(t), 'Dashboard ohne technische Platzhalter (undefined/NaN/null)', t.match(/.{20}(undefined|\[object|NaN|null).{20}/)?.[0])
    const cards = await b.ev(`document.querySelectorAll('.immo-layout__body .v-card, main section, main [class*=section-card]').length`)
    check(cards >= 4, 'Dashboard zeigt Karten', 'Anzahl ' + cards)
    check(!(await b.ev(`!!document.querySelector('.immo-layout__body .v-alert .mdi-close-circle')`)), 'Dashboard zeigt keine rote Fehlerleiste')
    await b.shot('02-dashboard')
    drain(b, 'dashboard')
}

// Eigentümer → Grundstück → Haus → Einheit über das Formular anlegen
const metaCache = {}
async function colLabel(b, entity, col) {
    metaCache[entity] ||= (await b.api_call('metaEntity', { entity })).payload.results.meta
    const dbl = metaCache[entity].columns.find(c => c.name === col)?.label || col
    // gleiche Funktion wie die Oberfläche (übersetzt auch Rückfall-Bezeichnungen)
    const l = await b.ev(`import('/src/features/immo/composables/useImmoFormat.js').then(m => m.fieldLabel(${JSON.stringify(entity)}, ${JSON.stringify(col)}, ${JSON.stringify(dbl)}))`)
    return String(l).replace(/\s*\*$/, '')
}
async function createVia(b, entity, fields, label, soft = false) {
    const fail = soft ? (n, d = '') => console.log(`HINWEIS (Kandidat übersprungen) ${n}  ${String(d).slice(0, 160)}`) : fail_
    const check = soft ? (c, n, d) => { if (!c) fail(n, d); else ok(n); return c } : check_
    const route = await b.push({ name: 'immo-entities', params: { entity } })
    const open = await b.click(T('immo.new'))
    if (!check(open, `${label}: Schaltfläche „Neu“ vorhanden`, route)) return null
    await b.waitFor(`!!window.__s.scope().querySelector('.v-form')`, 8000)
    for (const [col, v] of Object.entries(fields)) {
        const k = await colLabel(b, entity, col)
        if (v && typeof v === 'object') { const r = await b.pick(k, v.option, v.search); if (r !== true) { fail(`${label}: Feld „${k}“ wählen`, r); await b.shot('err-' + entity); await b.closeDialogs(); return null } }
        else { const r = await b.fill(k, v); if (r !== true) { fail(`${label}: Feld „${k}“ füllen`, r); await b.closeDialogs(); return null } }
    }
    const before = (await b.api_call('entityList', { entity, limit: 1 })).payload?.results?.total
    const clicked = await b.click(T('immo.save'))
    await b.settle(600)
    const stillOpen = await b.dialogOpen()
    if (stillOpen) { fail(`${label}: Speichern schließt den Dialog`, (await b.scopeText(600)).replace(/\n+/g, ' | ')); await b.shot('err-' + entity); await b.closeDialogs(); return null }
    const after = (await b.api_call('entityList', { entity, limit: 5, sort: [{ column: 'id', dir: 'desc' }] })).payload?.results
    const row = after?.rows?.[0]
    if (!check(after && after.total === before + 1 && row, `${label}: Datensatz wurde angelegt`, `vorher ${before}, nachher ${after?.total}`)) return null
    made.push({ entity, id: row.key })
    return row.key
}

S.tree = async b => {
    const party = (await b.api_call('entityList', { entity: 'parties_immo', limit: 1 })).payload?.results?.rows?.[0]
    check(!!party, 'Testperson vorhanden (Eigentümer braucht eine Person)')
    const oid = await createVia(b, 'owners_immo', { party_id: { search: '' }, short_name: stamp.slice(0, 20) + ' E' }, 'Eigentümer')
    const pid = await createVia(b, 'plots_immo', { name: stamp + ' Grundstück' }, 'Grundstück')
    const bid = await createVia(b, 'buildings_immo', { name: stamp + ' Haus', building_type_code: {} }, 'Haus')
    let uid = null
    if (bid) uid = await createVia(b, 'units_immo', { name: stamp + ' Einheit', unit_type_code: {}, building_id: {} }, 'Einheit')
    Object.assign(ctx, { owner: oid, plot: pid, building: bid, unit: uid })
    for (const [name, id] of [['immo-owner', oid], ['immo-plot', pid], ['immo-building', bid], ['immo-unit', uid]]) {
        if (!id) { fail(`Detailseite ${name}: kein Datensatz zum Öffnen`); continue }
        await b.push({ name, params: { id } }); await b.settle(700)
        const t = await b.text('.immo-layout__body', 1500)
        check(t.length > 40 && !/undefined|\[object/.test(t), `Detailseite ${name} zeigt Inhalt`, t.slice(0, 120).replace(/\n/g, ' | '))
        await b.shot('03-' + name)
    }
    await b.push({ name: 'immo-objects' }); await b.settle(900)
    const rows = await b.ev(`document.querySelectorAll('.immo-layout__body .immo-tree, main [class*=tree]').length`)
    check(rows > 0, 'Objekt-Baum sichtbar', 'Elemente ' + rows)
    await b.shot('03-objects')
    drain(b, 'tree')
}

S.routes = async b => {
    const params = { id: ctx.owner || 1 }
    const list = [['immo', {}], ['immo-objects', {}], ['immo-owner', { id: ctx.owner }], ['immo-plot', { id: ctx.plot }], ['immo-building', { id: ctx.building }], ['immo-unit', { id: ctx.unit }],
        ['immo-parties', {}], ['immo-party', { id: (await b.api_call('entityList', { entity: 'parties_immo', limit: 1 })).payload?.results?.rows?.[0]?.key }],
        ['immo-processes', {}], ['immo-clarifications', {}], ['immo-compliance', {}], ['immo-reminders', {}], ['immo-entities-overview', {}], ['immo-settings', {}]]
    const proc = ctx.process ? { id: ctx.process } : (await b.api_call('immo_process_list', {})).payload?.results?.processes?.[0]
    if (proc) list.push(['immo-process', { id: proc.id }])
    for (const [name, p] of list) {
        if (Object.values(p).some(v => v == null)) { fail(`Route ${name}: Parameter fehlt`); continue }
        const r = await b.push({ name, params: p }); await b.settle(700)
        const rt = await b.route()
        const t = await b.text('.immo-layout__body', 3000)
        const errBar = await b.ev(`!!document.querySelector('.immo-layout__body .v-alert .mdi-close-circle')`)
        check(rt.name === name && t.trim().length > 30 && !errBar && !/undefined|\[object Object\]|NaN/.test(t), `Route ${name}`, `${r} | ${errBar ? 'FEHLERLEISTE: ' + t.slice(0, 200).replace(/\n/g, ' | ') : t.slice(0, 80).replace(/\n/g, ' | ')}`)
        await b.shot('04-' + name)
    }
    // Tiefer Link per vollständigem Seitenaufruf
    await b.goto(await b.ev(`document.querySelector('#app').__vue_app__.config.globalProperties.$router.resolve({name:'immo-settings'}).fullPath`))
    check((await b.route()).name === 'immo-settings', 'Direktaufruf der Einstellungen per URL (Neuladen)')
    for (const tab of ['legal', 'rules', 'roles', 'numbers', 'settings', 'check']) { await b.push({ name: 'immo-settings', query: { tab } }); await b.settle(500) }
    const unk = await b.push({ name: 'immo-entities', params: { entity: 'gibt_es_nicht_immo' } })
    check(/Hinweis|nicht|unbekannt|unknown|not/i.test(await b.text('.immo-layout__body', 400)), 'Unbekannte Tabelle zeigt Erklärung statt leerer Seite')
    drain(b, 'routes')
}

S.explorer = async b => {
    const boot = (await b.api_call('boot', { with_entities: true, slim: true })).payload.results
    const byArea = {}
    for (const e of boot.entities) { if (e.access?.read && !e.is_child) (byArea[e.area] ||= []).push(e) }
    const pickE = []
    // 14 Bereiche: je 2 (erst Nicht-Katalog), danach auffüllen bis 25
    for (const a of Object.keys(byArea)) { const l = byArea[a].filter(e => !e.catalog); pickE.push(...l.slice(0, 2)); if (pickE.length >= 22) break }
    for (const a of Object.keys(byArea)) { const l = byArea[a].filter(e => e.catalog); pickE.push(...l.slice(0, 1)); if (pickE.length >= 25) break }
    const uniq = [...new Map(pickE.map(e => [e.entity, e])).values()].slice(0, 25)
    check(uniq.length >= 25, `${uniq.length} Entitäten zum Öffnen gewählt`)
    await b.push({ name: 'immo-entities-overview' }); await b.settle()
    for (const e of uniq) {
        await b.push({ name: 'immo-entities', params: { entity: e.entity } })
        await b.waitFor(`!document.querySelector('.immo-layout__body .v-progress-linear')`, 6000)
        const t = await b.text('.immo-layout__body', 1500)
        const errBar = await b.ev(`!!document.querySelector('.immo-layout__body .v-alert .mdi-close-circle')`)
        let good = t.trim().length > 20 && !errBar && !/undefined|\[object Object\]/.test(t)
        let formNote = ''
        if (e.access.create && !e.catalog || (e.catalog && e.access.create)) {
            const opened = await b.click(T('immo.new'))
            if (opened) {
                const f = await b.waitFor(`!!window.__s.scope().querySelector('.v-form .v-input')`, 8000)
                const dt = await b.scopeText(500)
                if (!f) { good = false; formNote = ' Formular ohne Felder: ' + dt.replace(/\n/g, ' | ').slice(0, 150) }
                await b.closeDialogs()
            } else formNote = ' (kein Neu-Knopf)'
        }
        check(good, `Explorer ${e.entity}: Liste + Neu-Formular${formNote}`, errBar ? t.slice(0, 160).replace(/\n/g, ' | ') : '')
    }
    drain(b, 'explorer', {})
}

S.crud = async b => {
    // Kandidaten: nur Pflichtspalten vom Typ Text/Katalog, keine Prüfungen, nicht System
    const boot = (await b.api_call('boot', { with_entities: true, slim: true })).payload.results
    const cands = []
    for (const e of boot.entities) {
        if (e.catalog || e.is_child || e.readonly || e.entity === 'contracts_immo' || !e.access?.create || !e.access?.update || !e.access?.delete) continue
        if (cands.length >= 40) break
        const m = (await b.api_call('metaEntity', { entity: e.entity })).payload?.results?.meta
        if (!m || m.readonly) continue
        const req = m.columns.filter(c => c.required && !c.readonly && !c.default_today)
        if (!req.length || req.length > 3) continue
        if (!req.every(c => ['text', 'longtext', 'choice'].includes(c.kind) && (c.kind !== 'choice' || c.ref?.type === 'catalog'))) continue
        if ((m.checks || []).some(c => c.kind !== 'check')) continue
        cands.push({ entity: e.entity, req: req.map(c => ({ name: c.name, label: c.label, kind: c.kind })), m })
    }
    const prefer = ['plots_immo', 'parties_immo', 'assets_immo', 'obligations_immo', 'clause_templates_immo']
    cands.sort((x, y) => (prefer.indexOf(y.entity) + 1) - (prefer.indexOf(x.entity) + 1))
    let done = 0, tried = 0
    for (const c of cands) {
        if (done >= 5 || tried >= 12) break
        tried++
        const fields = {}
        for (const r of c.req) fields[r.name] = r.kind === 'choice' ? {} : `${stamp} ${r.name}`
        const id = await createVia(b, c.entity, fields, `CRUD ${c.entity} anlegen`, true)
        if (!id) { await b.shot('crud-' + c.entity); continue }
        // ändern: erstes Textpflichtfeld
        const tcol = c.req.find(r => r.kind !== 'choice')
        let changed = true
        if (tcol) {
            await b.push({ name: 'immo-record', params: { entity: c.entity, id } }); await b.settle(600)
            const ed = await b.click(T('immo.edit'))
            if (check(ed, `CRUD ${c.entity}: Bearbeiten-Knopf`)) {
                await b.waitFor(`!!window.__s.scope().querySelector('.v-form')`, 6000)
                await b.fill(await colLabel(b, c.entity, tcol.name), `${stamp} geändert`)
                await b.click(T('immo.save')); await b.settle(600)
                const g = (await b.api_call('entityGet', { entity: c.entity, id })).payload?.results
                changed = check(JSON.stringify(g?.values || {}).includes('geändert'), `CRUD ${c.entity}: Änderung gespeichert`)
                await b.closeDialogs()
            } else changed = false
        }
        // löschen
        await b.push({ name: 'immo-record', params: { entity: c.entity, id } }); await b.settle(600)
        const dl = await b.click(T('immo.delete'))
        if (check(dl, `CRUD ${c.entity}: Löschen-Knopf`)) {
            await b.waitFor(`!!document.querySelector('.v-overlay--active .v-card')`, 4000)
            const sc = await b.scopeText(300)
            // Bestätigen: letzter „Löschen“-Knopf im Dialog
            await b.click(T('immo.delete'))
            await b.settle(700)
            const g = await b.api_call('entityGet', { entity: c.entity, id })
            const gone = g.success === false && /NOT_FOUND/.test(g.text || '')
            check(gone, `CRUD ${c.entity}: gelöscht`, gone ? '' : sc.replace(/\n/g, ' | '))
            if (gone) { const i = made.findIndex(x => x.entity === c.entity && x.id === id); if (i >= 0) made.splice(i, 1); done++ }
        }
        await b.closeDialogs()
    }
    check(done >= 5, `Anlegen/Ändern/Löschen für ${done} Entitäten durchgespielt (Ziel 5)`, `versucht: ${tried}`)
    drain(b, 'crud', {})
}

S.process = async b => {
    await b.push({ name: 'immo-processes', query: { tab: 'start' } }); await b.settle(900)
    const tpl = await b.ev(`[...document.querySelectorAll('.immo-layout__body .immo-pstart__tpl')].length`)
    check(tpl > 0, 'Vorgangs-Katalog zeigt Vorlagen', 'Anzahl ' + tpl)
    await b.shot('05-start')
    // Vorlage mit Bezug Haus suchen: erste Vorlage anklicken und Bezug wählen
    const names = await b.ev(`[...document.querySelectorAll('.immo-layout__body .immo-pstart__tpl')].map(e=>e.innerText.split('\\n')[0])`)
    let started = false
    for (const nm of names.slice(0, 8)) {
        await b.push({ name: 'immo-processes', query: { tab: 'start' } })
        const ok_ = await b.ev(`(()=>{const e=[...document.querySelectorAll('.immo-layout__body .immo-pstart__tpl')].find(x=>x.innerText.startsWith(${JSON.stringify(nm)})); if(!e) return false; e.click(); return true})()`)
        await sleep(500)
        if (!ok_) continue
        const hasField = await b.ev(`!!window.__s.scope().querySelector('.v-input')`)
        if (!hasField) { await b.closeDialogs(); continue }
        const lab = await b.ev(`(window.__s.scope().querySelector('.v-input .v-label')||{}).textContent`)
        const r = await b.pick(lab || '', null, '')
        if (r !== true) { await b.closeDialogs(); continue }
        await b.click(T('immo.process.start.go')); await b.settle(1200)
        const rt = await b.route()
        if (rt.name === 'immo-process') { started = true; ctx.process = rt.path.match(/(\d+)$/)?.[1]; ctx.process_name = nm; break }
        await b.closeDialogs()
    }
    if (!check(started, 'Vorgang aus dem Katalog gestartet', names.slice(0, 3).join(' / '))) { drain(b, 'process'); return }
    await b.shot('05-process')
    // Schritte durchlaufen: so lange der erste offene Schritt „Erledigt“/„Weiter“ anbietet
    let steps = 0
    for (let i = 0; i < 6; i++) {
        const t = await b.text('.immo-layout__body', 3000)
        const clicked = await b.ev(`(()=>{const w=['${T('immo.process.step.done')}','${T('immo.process.step.complete')}','${T('immo.process.action.done')}']; const sc=document.querySelector('.immo-layout__body'); const e=[...sc.querySelectorAll('button')].filter(window.__s.vis).find(x=>!x.disabled&&w.some(s=>s&&x.innerText.trim().includes(s))); if(!e) return false; e.click(); return e.innerText.trim()})()`)
        await b.settle(900)
        if (!clicked) break
        steps++
    }
    ok(`Vorgang geöffnet; ${steps} Schritt(e) per Knopf erledigt`)
    await b.shot('05-process-after')
    const t2 = await b.text('.immo-layout__body', 3000)
    check(!/undefined|\[object/.test(t2), 'Vorgangsansicht ohne technische Platzhalter')
    drain(b, 'process', { allowApi: [] })
}

S.clarification = async b => {
    await b.push({ name: 'immo-clarifications' }); await b.settle(800)
    const created = await b.click(T('immo.clarification.create'))
    if (check(created, 'Klärungspunkt: Schaltfläche „Anlegen“')) {
        await b.waitFor(`!!window.__s.scope().querySelector('.v-input')`, 4000)
        await b.fill(T('immo.clarification.question'), stamp + ' Frage')
        await b.fill(T('immo.clarification.explanation'), stamp + ' Erläuterung')
        await b.shot('06-klaerung-dialog')
        await b.click(T('immo.save')); await b.settle(900)
        const still = await b.dialogOpen()
        if (still) { fail('Klärungspunkt anlegen: Dialog bleibt offen', (await b.scopeText(500)).replace(/\n/g, ' | ')); await b.closeDialogs() } else ok('Klärungspunkt angelegt')
    }
    const found = (await b.text('.immo-layout__body', 80000)).includes(stamp + ' Frage')
    check(found, 'Neuer Klärungspunkt erscheint in der Liste')
    if (found) {
        const opened = await b.ev(`(()=>{const a=[...document.querySelectorAll('.immo-clar')].find(x=>x.innerText.includes(${JSON.stringify(stamp + ' Frage')})); const bt=[...a.querySelectorAll('button')].find(x=>x.innerText.includes(${JSON.stringify(T('immo.clarification.answer'))})); if(!bt) return false; bt.click(); return true})()`)
        await sleep(500)
        check(opened, 'Klärungspunkt: „Beantworten“ öffnet das Antwortfeld')
        if (opened) {
            const f = await b.fill(T('immo.clarification.your_answer'), 'Ja, erledigt')
            check(f === true, 'Klärungspunkt: Antwortfeld füllbar', String(f))
            await b.shot('06-klaerung-antwort')
            const sent = await b.ev(`(()=>{const a=[...document.querySelectorAll('.immo-clar')].find(x=>x.innerText.includes(${JSON.stringify(stamp + ' Frage')})); const bt=[...a.querySelectorAll('button')].find(x=>x.innerText.includes(${JSON.stringify(T('immo.clarification.submit'))})); if(!bt||bt.disabled) return false; bt.click(); return true})()`)
            await b.settle(900)
            if (await b.dialogOpen()) { await b.click(T('immo.clarification.confirm')) || await b.click(T('immo.clarification.submit')); await b.settle(900) }
            const t3 = await b.text('.immo-layout__body', 4000)
            check(sent && !t3.includes(stamp + ' Frage'), 'Klärungspunkt beantwortet und aus der offenen Liste verschwunden', sent ? t3.slice(0, 200).replace(/\n/g, ' | ') : 'Senden-Knopf fehlt/gesperrt')
        }
    }
    await b.shot('06-klaerung')
    drain(b, 'clarification', {})
}

S.compliance = async b => {
    await b.push({ name: 'immo-compliance' }); await b.settle(900)
    await b.shot('07-rechtspruefung')
    check((await b.text('.immo-layout__body', 300)).length > 30, 'Rechtsprüfung: Übersicht zeigt Inhalt')
    // Dialog über Detailseite des Hauses
    if (ctx.building) {
        await b.push({ name: 'immo-building', params: { id: ctx.building } }); await b.settle(800)
        const opened = await b.click(T('immo.compliance.check')) || await b.click(T('immo.compliance.title'))
        if (check(opened, 'Rechtsprüfungs-Dialog über das Haus geöffnet')) {
            await b.waitFor(`!!document.querySelector('.v-overlay--active .v-card')`, 5000); await b.settle(900)
            const t = await b.scopeText(1500)
            check(t.trim().length > 30 && !/undefined|\[object/.test(t), 'Rechtsprüfungs-Dialog zeigt Inhalt', t.slice(0, 120).replace(/\n/g, ' | '))
            await b.shot('07-dialog')
            await b.closeDialogs()
        }
    }
    drain(b, 'compliance', {})
}

S.security = async b => {
    // Sonderzeichen in Dateinamen, Titeln und Notizen werden als Text dargestellt, nie als HTML
    if (!ctx.building) { fail('security: kein Haus für den Test'); return }
    const evil = '<img src=x onerror="window.__xss=1">'
    await b.ev('window.__xss = undefined')
    const up = await b.ev(`(async()=>{const f=new FormData(); f.append('action','immoDocumentUpload'); f.append('file', new Blob(['Testinhalt '+Date.now()],{type:'text/plain'}), ${JSON.stringify(evil + '.txt')}); f.append('payload', JSON.stringify({title: ${JSON.stringify(evil + ' Titel')}, main_entity_type:'building', main_entity_id:${Number(ctx.building)}, links:[{entity_type:'building', entity_id:${Number(ctx.building)}}]})); const r=await fetch('/api/immo/',{method:'POST',body:f}); return r.json()})()`)
    const note = await b.api_call('immoNotesSave', { entity_type: 'building', entity_id: ctx.building, body: evil + ' <b>fett</b> & "Anführung" \'x\'' })
    console.log('HINWEIS Upload:', up.success ? 'ok' : up.text, '| Notiz:', note.success ? 'ok' : note.text)
    await b.push({ name: 'immo-building', params: { id: ctx.building } }); await b.settle(700)
    for (const k of ['documents', 'notes']) {
        await b.click(T('immo.attachment.' + k)); await b.settle(700)
        const t = await b.text('.immo-layout__body', 3000)
        const dom = await b.ev(`({xss: window.__xss, imgs: document.querySelectorAll('.immo-layout__body img[src="x"]').length, bold: [...document.querySelectorAll('.immo-layout__body b')].filter(e=>e.textContent==='fett').length})`)
        check(dom.xss === undefined && dom.imgs === 0 && dom.bold === 0, `Reiter ${k}: Sonderzeichen werden nicht als HTML ausgeführt`, JSON.stringify(dom))
        if ((k === 'notes' && note.success) || (k === 'documents' && up.success)) check(t.includes('<img'), `Reiter ${k}: Sonderzeichen erscheinen als sichtbarer Text`, t.slice(0, 150).replace(/\n/g, ' | '))
    }
    await b.shot('10-sicherheit')
    drain(b, 'security', {})
}

S.lang = async b => {
    for (const [l, word] of [['en', 'Properties|Real estate|Immo'], ['pl', 'Nieruchomo']]) {
        await b.ev(`localStorage.setItem('oserp-locale', ${JSON.stringify(l)})`)
        await b.goto('/'); LANG = l; await b.settle(600)
        const r = await b.push({ name: 'immo' })
        const t = await b.text('.immo-layout__body', 800)
        check(!t.includes(TXT.de['immo.dashboard.title']) || l === 'de', `Sprache ${l}: Dashboard-Titel wechselt`, t.slice(0, 80).replace(/\n/g, ' | '))
        check(new RegExp('/' + (l === 'en' ? 'real-estate|property|immo' : 'nieruchomosci'), 'i').test(r), `Sprache ${l}: Route bleibt gültig`, r)
        for (const [name, p] of [['immo-objects', {}], ['immo-building', { id: ctx.building }], ['immo-processes', {}], ['immo-clarifications', {}], ['immo-entities-overview', {}], ['immo-settings', {}]]) {
            if (p.id === null || (name === 'immo-building' && !ctx.building)) continue
            await b.push({ name, params: p }); const rt = await b.route(); const tx = await b.text('.immo-layout__body', 400)
            check(rt.name === name && tx.length > 20, `Sprache ${l}: Route ${name}`, rt.path)
        }
        await b.shot('08-' + l)
        // Direktaufruf einer Sprach-URL
        const fp = await b.ev(`document.querySelector('#app').__vue_app__.config.globalProperties.$router.currentRoute.value.fullPath`)
        drain(b, 'lang-' + l, {})
    }
    await b.ev(`localStorage.setItem('oserp-locale', 'de')`); await b.goto('/'); LANG = 'de'
    await b.settle(400); b.logs.length = 0
}

// Entwicklungshilfe: --only=dbg --dbg=<datei.mjs> (exportiert default async (b, {T, createVia, ctx}))
S.dbg = async b => { const m = await import(path.resolve(String(args.dbg))); await m.default(b, { T, createVia, ctx, drain }) }

async function mobile() {
    const b = await launch({ W: 390, H: 844, mobile: true })
    try {
        await setup(b); LANG = 'de'
        await b.goto('/')
        await b.push({ name: 'immo' })
        const routes = [['immo', {}], ['immo-objects', {}], ['immo-building', { id: ctx.building }], ['immo-parties', {}], ['immo-processes', {}], ['immo-clarifications', {}], ['immo-reminders', {}], ['immo-compliance', {}], ['immo-entities-overview', {}], ['immo-settings', {}]]
        for (const [name, p] of routes) {
            if (name === 'immo-building' && !ctx.building) continue
            await b.push({ name, params: p }); await b.settle(700)
            const o = await b.overflow()
            check(o.sw <= o.cw + 2 && !o.bad.length, `390 px: ${name} ohne horizontale Überbreite`, `scrollWidth ${o.sw} > ${o.cw}; ${o.bad.join(', ')}`)
            await b.shot('09-' + name)
        }
        // Dialog bedienbar
        await b.push({ name: 'immo-entities', params: { entity: 'plots_immo' } })
        const opened = await b.click(T('immo.new'))
        if (check(opened, '390 px: Neu-Dialog öffnet')) {
            await b.waitFor(`!!window.__s.scope().querySelector('.v-form .v-input')`, 6000)
            const r = await b.ev(`(()=>{const c=document.querySelector('.v-overlay--active .v-card'); const rc=c.getBoundingClientRect(); const save=[...c.querySelectorAll('button')].find(x=>x.innerText.includes(${JSON.stringify(T('immo.save'))})); const sr=save&&save.getBoundingClientRect(); return {w:rc.width,right:rc.right,savein:!!sr, saveVisibleX: sr? sr.left>=0 && sr.right<=window.innerWidth+1:false}})()`)
            check(r.right <= 392 && r.savein && r.saveVisibleX, '390 px: Dialog passt in die Breite, Speichern erreichbar', JSON.stringify(r))
            await b.shot('09-dialog'); await b.closeDialogs()
        }
        // Menü/Suche
        drain(b, 'mobile', {})
    } finally { b.close() }
}

async function cleanup(b) {
    if (keep) { console.log('HINWEIS --keep: Testdaten bleiben (' + made.length + ')'); return }
    // Vorgänge sind über die API nicht löschbar (readonly): Wegwerf-Datenbank, daher per SQL über devstack.sh
    const sqlq = q => { try { return execFileSync(path.join(here, 'devstack.sh'), ['sql', q], { encoding: 'utf8' }) } catch (e) { return String(e.message).slice(0, 100) } }
    sqlq(`DELETE FROM processes_immo WHERE entity_type = 'building' AND entity_id IN (SELECT id FROM buildings_immo WHERE name LIKE 'Rauchtest%')`)
    for (const [ent, col] of [['units_immo', 'name'], ['buildings_immo', 'name'], ['plots_immo', 'name'], ['owners_immo', 'short_name']]) {
        const l = await b.api_call('entityList', { entity: ent, search: 'Rauchtest', limit: 100 })
        for (const row of l.payload?.results?.rows || []) { const r = await b.api_call('entityDelete', { entity: ent, id: row.key }); if (r.success === false) console.log(`HINWEIS Aufräumen ${ent} ${row.key}: ${r.text}`) }
    }
    const cl = await b.api_call('entityList', { entity: 'clarifications_immo', search: 'Rauchtest', limit: 50 })
    for (const row of cl.payload?.results?.rows || []) await b.api_call('entityDelete', { entity: 'clarifications_immo', id: row.key })
    for (const m of made.reverse()) {
        const r = await b.api_call('entityDelete', { entity: m.entity, id: m.id })
        if (r.success === false && r.text !== 'IMMO_NOT_FOUND') console.log(`HINWEIS Aufräumen ${m.entity} ${m.id}: ${r.text}`)
    }
    // Reste früherer Läufe (Kennung)
    const left = await b.api_call('entityList', { entity: 'processes_immo', limit: 1 })
    b.logs.length = 0; b.api.length = 0
}

// ---------------------------------------------------------------------------------------------------------------
// Hilfsfunktion: ein eigenständiges Rauchtest-Skript starten und sein Ergebnis auswerten ("N von M Prüfungen bestanden", Ausgang 0/1)
function runScript(name, file, extra = []) {
    let out = '', code = 0
    try { out = execFileSync('node', [file, ...extra], { encoding: 'utf8', timeout: 900000, maxBuffer: 64 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'] }) } catch (e) { out = String(e.stdout || '') + String(e.stderr || ''); code = e.status || 1 }
    const m = out.match(/(\d+) von (\d+) Pr(?:ü|ue)fungen bestanden/) || out.match(/Ergebnis: (\d+) von (\d+)/)
    const bad = out.split('\n').filter(l => /^FEHLER|^FAIL|✗/.test(l)).slice(0, 6)
    if (code === 0 && (!m || m[1] === m[2])) ok(`${name}: ${m ? m[0] : 'Ausgang 0'}`)
    else fail(`${name}: Ausgang ${code}${m ? ', ' + m[0] : ''}`, bad.join(' | ').slice(0, 400))
}
S.nav = async () => runScript('nav.mjs', path.join(here, 'smoke/nav.mjs'))
S.areas = async () => {
    for (const f of ['contracts', 'money', 'meters', 'finance', 'documents', 'i18n-w2', 'finance-i18n', 'billing', 'tariff', 'object']) {
        const file = path.join(here, 'smoke', f + '.mjs')
        if (fs.existsSync(file)) runScript(`smoke/${f}.mjs`, file)
    }
}
const order = ['boot', 'dashboard', 'tree', 'process', 'clarification', 'compliance', 'routes', 'explorer', 'crud', 'security', 'lang', 'nav', ...(only?.includes('areas') || args.all ? ['areas'] : [])]
const b = await launch()
const t0 = Date.now()
try {
    await setup(b)
    await b.goto('/')
    for (const name of (only && only.includes('dbg') ? ['dbg'] : order)) {
        if (only && !only.includes(name)) continue
        console.log(`--- ${name}`)
        try { await S[name](b) } catch (e) { fail(`${name}: Abbruch`, e.message.slice(0, 300)); await b.shot('abbruch-' + name).catch(() => {}) }
        await b.closeDialogs().catch(() => {})
    }
    await cleanup(b)
} finally { b.close() }
if (!only || only.includes('mobile')) { console.log('--- mobile'); try { await mobile() } catch (e) { fail('mobile: Abbruch', e.message.slice(0, 300)) } }
console.log(`\nErgebnis: ${checks - failures} von ${checks} Prüfungen bestanden, ${failures} Fehler, ${Math.round((Date.now() - t0) / 1000)} s`)
if (failures) console.log('Fehlgeschlagen:\n  ' + report.join('\n  '))
process.exit(failures ? 1 : 0)
