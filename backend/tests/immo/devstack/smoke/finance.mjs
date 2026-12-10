// Rauchtest und Durchlauf des Bereichs Ankauf, Finanzierung, Steuer, Betrieb (Kürzel u4) - Chromium headless über das DevTools-Protokoll.
// Voraussetzung: devstack.sh start --vite       Aufruf: node backend/tests/immo/devstack/smoke/finance.mjs [--only=a,b] [--shots=<verzeichnis>]
// Abschnitte: pages candidate calc offer convert loan obligation handover recommendation
// Prüft je Abschnitt: Konsolenfehler, vue-i18n-Warnungen, Vue-Warnungen und API-Antworten mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB.
// Testdaten tragen die Kennung "U4 Rauchtest" (neutral: Musterstrasse 1). Bildschirmfotos bei 1400 und 390 Pixel nach <shots>.
import { spawn, execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const root = path.resolve(here, '../../../..')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const keep = !!args.keep
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'u4')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const stamp = 'U4 Rauchtest ' + new Date().toISOString().slice(5, 16).replace('T', ' ')
const sleep = ms => new Promise(r => setTimeout(r, ms))
const loc = l => JSON.parse(fs.readFileSync(path.join(root, 'src/features/immo/views/finance/locales', l + '.json'), 'utf8'))
const flat = (o, p = '', out = {}) => { for (const [k, v] of Object.entries(o)) { const kk = p ? p + '.' + k : k; if (v && typeof v === 'object') flat(v, kk, out); else out[kk] = v } return out }
const TXT = { de: flat(loc('de')), en: flat(loc('en')) }
let LANG = 'de'
const T = k => { const kk = k.startsWith('immo.') ? k : 'immo.finance.' + k; return TXT[LANG][kk] ?? TXT.de[kk] ?? kk }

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
    // Vite-Fehlerleiste anderer Bereiche (laufende Arbeiten) darf die Bedienung dieses Rauchtests nicht verdecken
    await b.send('Page.addScriptToEvaluateOnNewDocument', { source: "document.addEventListener('DOMContentLoaded',()=>{const s=document.createElement('style');s.textContent='vite-error-overlay{display:none!important}';document.head.appendChild(s)})" })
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
    const bad = api.filter(a => /IMMO_(INTERNAL|FUNCTION_UNKNOWN|NOT_IMPLEMENTED|BAD_REQUEST|SCHEMA_MISSING|DB)/.test(a.text || '') && !allowApi.includes(a.fn))
    if (bad.length) fail(`${name}: API-Fehler`, [...new Set(bad.map(a => `${a.fn}=${a.text}`))].slice(0, 8).join(' | '))
    if (!i18n.length && !vue.length && !other.length && !bad.length) ok(`${name}: Konsole und API sauber`)
    return { logs, api }
}

// ---------------------------------------------------------------------------------------------------------------
// Abschnitte
// ---------------------------------------------------------------------------------------------------------------
const S = {}
const ctx = {}
const call = async (b, fn, payload = {}) => { const r = await b.api_call(fn, payload); if (r.success === false) throw new Error(`${fn}: ${r.text}`); return r.payload?.results ?? r.payload }
const body = (b, n = 4000) => b.text('.immo-layout__body', n)
const noRaw = (txt, name) => check(!/immo\.finance\.|undefined|\[object|NaN/.test(txt), `${name}: keine rohen Schlüssel oder Platzhalter`, (txt.match(/.{20}(immo\.finance\.|undefined|\[object|NaN).{20}/) || [])[0])

S.pages = async b => {
    for (const [name, params, label] of [
        ['immo-acquisition', {}, 'Ankauf'], ['immo-finance', {}, 'Finanzen'], ['immo-operations', {}, 'Betrieb'], ['immo-handover', {}, 'Übergabe'],
    ]) {
        const r = await b.push({ name, params }); await b.settle(900)
        const t = await body(b)
        check(t.length > 30, `Seite ${label} zeigt Inhalt`, r)
        noRaw(t, label)
        await b.shot('page-' + name)
        drain(b, label)
    }
    // Reiter der Finanzen und des Betriebs
    for (const tab of ['loans', 'tax', 'recommendations']) { await b.push({ name: 'immo-finance', query: { tab } }); await b.settle(900); noRaw(await body(b), 'Finanzen ' + tab); drain(b, 'Finanzen ' + tab) }
    for (const tab of ['obligations', 'assets', 'energy', 'insurance', 'defects', 'warranty', 'keys', 'rental', 'recommendations']) { await b.push({ name: 'immo-operations', query: { tab } }); await b.settle(900); noRaw(await body(b), 'Betrieb ' + tab); drain(b, 'Betrieb ' + tab) }
}

S.candidate = async b => {
    await b.push({ name: 'immo-acquisition' }); await b.settle(700)
    check(await b.click(T('acq.create')), 'Ankauf: Dialog „Neuer Kandidat“ öffnet')
    await b.waitFor(`!!window.__s.scope().querySelector('.v-input')`, 5000); await sleep(600)
    await b.shot('candidate-dialog')
    const fr = await b.fill(T('acq.f_title'), stamp + ' Haus')
    check(fr === true, 'Kandidat: Bezeichnung', String(fr) + ' ' + (await b.scopeText(300)).replace(/\n/g, '|'))
    await b.fill(T('acq.f_street'), 'Musterstrasse 1'); await b.fill(T('acq.f_zipcode'), '15344'); await b.fill(T('acq.f_city'), 'Strausberg')
    await b.fill(T('acq.f_price'), '300000'); await b.fill(T('acq.f_rent'), '18000'); await b.fill(T('acq.f_area'), '180')
    const own = await b.pick(T('acq.f_owner'), null)
    check(own === true, 'Kandidat: Käufer gewählt', String(own))
    check(await b.click('Speichern'), 'Kandidat: Speichern geklickt')
    await b.settle(900)
    const t = await body(b)
    check(t.includes(stamp), 'Kandidat erscheint in der Pipeline', t.slice(0, 200))
    const l = await call(b, 'entityList', { entity: 'prospects_immo', search: stamp, limit: 5 })
    ctx.prospect_id = l.rows?.[0]?.key
    check(!!ctx.prospect_id, 'Kandidat in der Datenbank', JSON.stringify(l.rows?.length))
    await b.shot('pipeline')
    drain(b, 'Kandidat')
}

S.calc = async b => {
    await b.push({ name: 'immo-prospect', params: { id: ctx.prospect_id }, query: { tab: 'calc' } }); await b.settle(1200)
    check(await b.waitFor(`document.body.innerText.includes(${JSON.stringify(T('calc.in.purchase_price'))})`, 6000), 'Kalkulation: Eingaben sichtbar')
    await b.fill(T('calc.in.interest_pct'), '3.8'); await b.fill(T('calc.in.repayment_pct'), '2'); await b.fill(T('calc.in.equity'), '60000')
    const reg = await b.pick(T('calc.in.grest_region_code'), 'Brandenburg')
    check(reg === true, 'Kalkulation: Bundesland gewählt (Kaufnebenkosten aus Daten)', String(reg))
    await b.settle(2500)
    check(await b.click(T('calc.preset.pessimistic')), 'Vergleichsfall: Vorschlag pessimistisch übernommen')
    await b.settle(3000)
    const t = await body(b, 9000)
    const nk = await b.ev(`[...document.querySelectorAll('main table tr, .immo-layout__body table tr')].find(r=>r.innerText.includes(${JSON.stringify(T('kpi.closing_total'))}))?.innerText`)
    check(nk && !/^[^\d]*0,00 €/.test(nk.replace(T('kpi.closing_total'), '')), 'Kaufnebenkosten nach Bundesland größer 0', String(nk).replace(/\s+/g, ' '))
    check(t.includes(T('kpi.net_yield')) && t.includes(T('kpi.cf_after_tax')), 'Kalkulation: Kennzahlen im Ergebnis')
    const cols = await b.ev(`document.querySelectorAll('main table thead th').length`)
    check(cols >= 3, 'Kalkulation: Basisfall und Vergleichsfall nebeneinander', 'Spalten ' + cols)
    noRaw(t, 'Kalkulation')
    const calcs = await call(b, 'entityList', { entity: 'prospect_calcs_immo', filters: [{ column: 'prospect_id', op: 'eq', value: ctx.prospect_id }], limit: 10 })
    check((calcs.total ?? calcs.rows.length) >= 2, 'Beide Szenarien sind gespeichert', 'Anzahl ' + calcs.total)
    await b.shot('calc')
    drain(b, 'Kalkulation')
}

S.offer = async b => {
    await b.push({ name: 'immo-prospect', params: { id: ctx.prospect_id }, query: { tab: 'financing' } }); await b.settle(1000)
    check(await b.click(T('fin.add')), 'Finanzierung: Angebotsdialog öffnet')
    await b.waitFor(`!!window.__s.scope().querySelector('.v-input')`, 5000)
    await b.fill(T('fin.amount'), '240000'); await b.fill(T('fin.rate'), '3.7'); await b.fill(T('fin.repayment'), '2'); await b.fill(T('fin.fixed'), '10')
    await b.pick(T('fin.lender'), null)
    await b.shot('offer-dialog')
    check(await b.click('Speichern'), 'Angebot: Speichern geklickt')
    await b.settle(1200)
    const t = await body(b)
    check(/3,7/.test(t), 'Angebot erscheint im Vergleich', t.slice(0, 300))
    await b.shot('offer')
    drain(b, 'Angebot')
}

S.convert = async b => {
    await b.push({ name: 'immo-prospect', params: { id: ctx.prospect_id }, query: { tab: 'closing' } }); await b.settle(1200)
    await b.shot('closing-before')
    const before = (await call(b, 'entityList', { entity: 'buildings_immo', limit: 1 })).total
    check(await b.click(T('close.convert_btn')), 'Abschluss: „In den Bestand übernehmen“')
    await b.settle(700)
    if (await b.dialogOpen()) { await b.shot('closing-confirm'); await b.click(T('close.convert_btn')) }
    await b.settle(2500)
    const p = await call(b, 'entityGet', { entity: 'prospects_immo', id: ctx.prospect_id })
    check(p.values?.status_code === 'converted', 'Kandidat hat den Status „übernommen“', p.values?.status_code)
    const after = (await call(b, 'entityList', { entity: 'buildings_immo', limit: 1 })).total
    check(after === before + 1, 'Objekt steht neu im Bestand (Gebäude)', `vorher ${before}, nachher ${after}`)
    const pr = await call(b, 'entityList', { entity: 'processes_immo', filters: [{ column: 'entity_type', op: 'eq', value: 'prospect' }, { column: 'entity_id', op: 'eq', value: ctx.prospect_id }], limit: 5 })
    check(pr.rows.length >= 1, 'Vorgang „Haus kaufen“ läuft am Kandidaten', JSON.stringify(pr.rows.map(r => r.label)))
    const t = await body(b)
    noRaw(t, 'Abschluss')
    await b.shot('closing-after')
    drain(b, 'Abschluss')
}

const SMALL = `(()=>{const out=[];for(const e of document.querySelectorAll('.u4-ho :is(button, a[href], input:not([type=hidden]), .v-btn, [role=button], select)')){const r=e.getBoundingClientRect();if(r.width===0||r.height===0)continue;if(e.tagName==='INPUT'&&['file','checkbox','radio'].includes(e.type))continue;if(e.closest('.v-field')&&!e.closest('.v-field__clearable'))continue;if(r.width<44||r.height<44)out.push((e.getAttribute('aria-label')||e.textContent||e.className).trim().slice(0,30)+' '+Math.round(r.width)+'x'+Math.round(r.height))}return out})()`
// Datei-Eingabe füllen (Nachweis hochladen)
async function upload(b, sel, file) {
    const doc = await b.send('DOM.getDocument', { depth: -1 })
    const q = await b.send('DOM.querySelector', { nodeId: doc.result.root.nodeId, selector: sel })
    if (!q.result?.nodeId) return false
    await b.send('DOM.setFileInputFiles', { files: [file], nodeId: q.result.nodeId })
    return true
}
const png = path.join(os.tmpdir(), 'u4-nachweis.png')
fs.writeFileSync(png, Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64'))

S.loan = async b => {
    await b.push({ name: 'immo-finance', query: { tab: 'loans' } }); await b.settle(900)
    check(await b.click(T('loan.create')), 'Darlehen: Dialog „Neues Darlehen“ öffnet')
    await b.waitFor(`!!window.__s.scope().querySelector('.v-input')`, 5000); await sleep(600)
    await b.fill(T('loan.name'), stamp + ' Darlehen')
    const own = await b.pick(T('tax.owner'), null)
    check(own === true, 'Darlehen: Eigentümer gewählt', String(own))
    await b.fill(T('loan.nominal'), '200000'); await b.fill(T('loan.rate'), '3.2'); await b.fill(T('fin.repayment'), '2')
    await b.fill(T('loan.term_from'), '2024-01-01'); await b.fill(T('loan.fixed_until'), '2027-01-01')
    await b.fill(T('loan.disbursed_on'), '2024-01-01'); await b.fill(T('loan.first_instalment'), '2024-02-01')
    await b.shot('loan-dialog')
    check(await b.click('Speichern'), 'Darlehen: Speichern')
    await b.settle(1500)
    const l = await call(b, 'getImmoLoans', {})
    const mine = l.loans.find(x => (x.title || '').includes(stamp))
    check(!!mine, 'Darlehen in der Liste', JSON.stringify(l.loans.map(x => x.title)))
    ctx.loan_id = mine?.loan_id
    await b.push({ name: 'immo-loan', params: { id: ctx.loan_id } }); await b.settle(1200)
    let t = await body(b, 5000)
    noRaw(t, 'Darlehensakte'); check(/200\.000/.test(t), 'Darlehensakte zeigt Darlehenssumme')
    await b.shot('loan-terms')
    for (const tab of ['schedule', 'events', 'radar']) {
        check(await b.click(T('loan.tab.' + tab)), `Darlehensakte: Reiter ${tab}`)
        await b.settle(1500)
        t = await body(b, 8000); noRaw(t, 'Darlehen ' + tab)
        await b.shot('loan-' + tab)
        if (tab === 'schedule') {
            const rows = await b.ev(`document.querySelectorAll('.u4-sched__table tbody tr').length`)
            check(rows > 10, 'Tilgungsplan hat Zeilen', 'Zeilen ' + rows)
            check(await b.ev(`!!document.querySelector('.u4-chart svg, svg.u4-chart')`), 'Tilgungskurve als Diagramm sichtbar')
        }
        if (tab === 'radar') {
            check(t.includes(T('term.s489')) && t.includes(T('term.unbinding')), 'Radar: § 489 und Hinweis „unverbindlich“ sichtbar')
            check(t.includes(T('term.mode_early')) && t.includes(T('term.mode_strict')), 'Radar: beide Lesarten sichtbar')
        }
    }
    // Sondertilgung erfassen
    await b.click(T('loan.tab.events')); await b.settle(900)
    check(await b.click(T('event.add')), 'Ereignis: Dialog öffnet')
    await b.waitFor(`!!window.__s.scope().querySelector('.v-input')`, 5000); await sleep(500)
    await b.fill(T('dep.amount'), '5000')
    await b.click('Speichern'); await b.settle(1500)
    const bal = await call(b, 'getImmoLoan', { loan_id: ctx.loan_id })
    check((bal.events || []).length >= 1, 'Ereignis gespeichert', JSON.stringify((bal.events || []).length))
    drain(b, 'Darlehen')
}

S.tax = async b => {
    await b.push({ name: 'immo-finance', query: { tab: 'tax' } }); await b.settle(1500)
    const ow = await b.pick(T('tax.owner'), null)
    check(ow === true, 'Steuer: Eigentümer gewählt', String(ow))
    await b.settle(800)
    for (const sec of ['depreciation', 'capex', 'annex', 'property', 'speculation']) {
        check(await b.click(T('tax.s.' + sec)), `Steuer: Abschnitt ${sec}`)
        await b.settle(1500)
        const t = await body(b, 6000); noRaw(t, 'Steuer ' + sec)
        check(t.includes(T('tax.no_advice')), `Steuer ${sec}: Hinweis „ersetzt keine Steuerberatung“`)
        await b.shot('tax-' + sec)
    }
    drain(b, 'Steuer')
}

S.obligation = async b => {
    // Reste früherer Läufe entfernen (Wegwerf-Datenbank), danach eine eigene, überfällige Pflicht anlegen: steht in der Liste ganz oben
    try { execFileSync(path.join(here, 'devstack.sh'), ['sql', "DELETE FROM obligation_records_immo WHERE obligation_id IN (SELECT id FROM obligations_immo WHERE note LIKE 'U4 Rauchtest%'); DELETE FROM obligations_immo WHERE note LIKE 'U4 Rauchtest%'"], { stdio: 'ignore' }) } catch { /* nichts zu entfernen */ }
    const o = await call(b, 'immoObligationSave', { obligation: { obligation_type_code: 'heating_service', building_id: ctx.building_id || 20, next_due_on: '2026-11-01', note: stamp } })
    ctx.obligation_id = o.obligation?.id
    await b.push({ name: 'immo-operations', query: { tab: 'obligations' } }); await b.settle(1500)
    let t = await body(b, 5000); noRaw(t, 'Pflichten')
    await b.shot('obligations')
    check(await b.clickSel(`li[data-obligation-id="${ctx.obligation_id}"] button`), 'Pflichten: „Erledigt“ an der eigenen Pflicht öffnet den Dialog')
    await b.waitFor(`!!window.__s.scope().querySelector('.v-input')`, 5000); await sleep(600)
    check(await b.click(T('ops.proof')), 'Pflichten: Nachweis hochladen öffnet')
    await b.waitFor(`!!document.querySelector('.v-overlay--active input[type=file]')`, 5000)
    check(await upload(b, '.v-overlay--active input[type=file]', png), 'Pflichten: Datei gewählt')
    await sleep(500)
    check(await b.click('Hochladen'), 'Pflichten: Nachweis hochgeladen'); await b.settle(1500)
    t = await b.scopeText(1500)
    check(t.includes(T('ops.proof_attached')), 'Pflichten: Nachweis am Dialog angehängt', t.slice(0, 200).replace(/\n/g, '|'))
    await b.shot('obligation-done')
    await b.click('Speichern'); await b.settle(1500)
    await b.shot('obligation-saved')
    const due = await call(b, 'immoObligationsDue', { horizon_days: 730 })
    const open = due.items.filter(i => i.obligation_id === ctx.obligation_id)
    check(open.length === 0 || open[0].last_done_on === new Date().toISOString().slice(0, 10), 'Pflicht ist erledigt und nicht mehr überfällig', JSON.stringify(open[0] || {}))
    const rec = execFileSync(path.join(here, 'devstack.sh'), ['sql', `SELECT count(*) || ':' || count(proof_document_id) FROM obligation_records_immo WHERE obligation_id = ${ctx.obligation_id}`], { encoding: 'utf8' }).match(/\d+:\d+/)?.[0]
    check(rec === '1:1', 'Erledigung mit Nachweis-Dokument gespeichert (1 Eintrag, 1 Nachweis)', String(rec))
    drain(b, 'Pflichten')
}

S.recommendation = async b => {
    await call(b, 'immoRecommendationsRefresh', {})
    await b.push({ name: 'immo-finance', query: { tab: 'recommendations' } }); await b.settle(1500)
    const t = await body(b, 5000); noRaw(t, 'Empfehlungen')
    const before = (await call(b, 'immoRecommendationsList', { status_code: 'open' })).recommendations.length
    check(before > 0, 'Empfehlungen: offene Empfehlungen vorhanden', 'Anzahl ' + before)
    check(await b.click(T('rec.how')), 'Empfehlung: Rechenweg aufgeklappt'); await b.settle(900)
    const how = await body(b, 6000)
    check(how.includes(T('rec.rule')), 'Empfehlung zeigt Regel und Rechenweg')
    await b.shot('recommendations')
    check(await b.click(T('rec.accept')), 'Empfehlung annehmen'); await b.settle(1800)
    const after = (await call(b, 'immoRecommendationsList', { status_code: 'open' })).recommendations.length
    check(after === before - 1, 'Empfehlung ist angenommen (nicht mehr offen)', `vorher ${before}, nachher ${after}`)
    drain(b, 'Empfehlungen')
}

S.diligence = async b => {
    // eigener, noch nicht übernommener Kandidat
    const pr = await call(b, 'saveImmoProspect', { prospect: { title: stamp + ' Prüfung', street: 'Musterstrasse 1', zipcode: '15344', city: 'Strausberg', asking_price: 250000, status_code: 'due_diligence', first_seen_on: '2026-12-01' } })
    ctx.dd_prospect_id = pr.prospect.id
    await b.push({ name: 'immo-prospect', params: { id: ctx.dd_prospect_id }, query: { tab: 'diligence' } }); await b.settle(1500)
    check(await b.click(T('dd.init')), 'Prüfung: Prüfliste anlegen')
    await b.settle(2000)
    let t = await body(b, 8000); noRaw(t, 'Prüfung')
    const rows = await b.ev(`document.querySelectorAll('.u4-card-list > li, .u4-table tbody tr').length`)
    check(rows >= 5, 'Prüfung: Prüfliste mit Punkten gefüllt', 'Zeilen ' + rows)
    check(t.includes(T('dd.light')), 'Prüfung: Risikoampel sichtbar')
    await b.shot('diligence')
    const items = await call(b, 'getImmoProspectRiskReport', { prospect_id: ctx.dd_prospect_id })
    check(!!items, 'Risikobericht liefert Daten', JSON.stringify(Object.keys(items || {})))
    drain(b, 'Prüfung')
}

S.compare = async b => {
    // zwei Kandidaten mit Kalkulation anlegen (Preis und Miete verschieden, damit eine Rangfolge entsteht)
    const titles = []
    for (const [i, price, rent] of [[1, 300000, 18000], [2, 420000, 21000]]) {
        const title = `${stamp} Vergleich ${i}`
        const pr = await call(b, 'saveImmoProspect', { prospect: { title, street: 'Musterstrasse ' + i, zipcode: '15344', city: 'Strausberg', asking_price: price, rent_net_cold_yearly: rent, status_code: 'watching', first_seen_on: '2026-12-01' } })
        await call(b, 'calcImmoProspect', { prospect_id: pr.prospect.id, inputs: { purchase_price: price, rent_actual_year: rent, equity: price * 0.2, interest_pct: 3.8, repayment_pct: 2 }, scenarios: [{ scenario_code: 'base', name: 'Basis', set: {} }] })
        titles.push(title)
    }
    await b.push({ name: 'immo-acquisition' }); await b.settle(1500)
    for (const title of titles) {
        const rc = await b.ev(`(()=>{const e=[...document.querySelectorAll('.immo-layout__body input[type=checkbox]')].find(x=>(x.closest('.v-card, li')||{}).innerText?.includes(${JSON.stringify(title)})); return e?window.__s.rectOf(e):null})()`)
        if (!check(!!rc, 'Vergleich: Kästchen am Kandidaten „' + title.slice(-12) + '“')) return
        await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: rc.x, y: rc.y }); await b.send('Input.dispatchMouseEvent', { type: 'mousePressed', x: rc.x, y: rc.y, button: 'left', clickCount: 1 }); await b.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x: rc.x, y: rc.y, button: 'left', clickCount: 1 }); await sleep(300)
    }
    await b.settle(500)
    check(await b.click(T('acq.compare').replace('{n}', '2')), 'Vergleich: Schaltfläche „2 Kandidaten vergleichen“')
    await b.settle(2000)
    const t = await b.scopeText(3000)
    noRaw(t, 'Vergleich')
    check(titles.every(x => t.includes(x)), 'Vergleich: beide Kandidaten in der Gegenüberstellung', t.slice(0, 300).replace(/\n/g, '|'))
    await b.shot('compare')
    drain(b, 'Vergleich')
}

S.split = async b => {
    await b.push({ name: 'immo-prospect', params: { id: ctx.prospect_id }, query: { tab: 'closing' } }); await b.settle(1500)
    await b.fill(T('close.land_share'), '25')
    check(await b.click(T('close.suggest')), 'Aufteilung: Vorschlag berechnen')
    await b.settle(2000)
    let t = await body(b, 6000)
    check(/Grundstück .*Gebäude .*Gebäudeanteil/.test(t.replace(/\n/g, ' ')) || t.includes('Vorschlag:'), 'Aufteilung: Vorschlag mit Grundstück und Gebäude', t.slice(0, 160).replace(/\n/g, '|'))
    check(await b.click(T('close.apply')), 'Aufteilung: übernehmen'); await b.settle(2000)
    const a = await call(b, 'getImmoAcquisitions', {})
    const row = (a.acquisitions || []).sort((x, y) => y.id - x.id)[0]
    check(Number(row?.price_land) === 75000, 'Aufteilung: 25 Prozent von 300.000 € als Grundstück gespeichert', JSON.stringify(row?.price_land))
    t = await body(b, 6000); noRaw(t, 'Aufteilung')
    await b.shot('split')
    drain(b, 'Aufteilung')
}

S.operations = async b => {
    // Energie: freundlicher Hinweis statt technischem Fehler
    const bl = await call(b, 'entityList', { entity: 'buildings_immo', limit: 1 })
    await b.push({ name: 'immo-operations', query: { tab: 'energy', building_id: bl.rows[0].key } }); await b.settle(1500)
    check(await b.click(T('energy.run')), 'Energie: Schätzung berechnen'); await b.settle(1500)
    const t = await body(b, 4000); noRaw(t, 'Energie')
    check(t.includes(T('energy.estimate_hint')), 'Energie: Hinweis „unverbindlich“ sichtbar')
    await b.shot('energy')
    drain(b, 'Energie', { allowApi: ['immoEnergyEstimate'] })
    for (const tab of ['assets', 'insurance', 'defects', 'warranty', 'keys', 'rental']) {
        await b.push({ name: 'immo-operations', query: { tab, building_id: bl.rows[0].key } }); await b.settle(1500)
        const x = await body(b, 5000); noRaw(x, 'Betrieb ' + tab)
        check(x.length > 80, `Betrieb ${tab}: zeigt Inhalt`)
        await b.shot('ops-' + tab)
        drain(b, 'Betrieb ' + tab)
    }
}

// Übergabeprotokoll am Handy (390 px, Touch): Wohnung, Räume, Zähler, Schlüssel, Unterschrift auf dem Bildschirm
async function handover() {
    const b = await launch({ W: 390, H: 844, mobile: true })
    try {
        await setup(b); await b.goto('/')
        // Testdaten der Wohnung über die API
        const units = await call(b, 'entityList', { entity: 'units_immo', limit: 50 })
        const unit = units.rows.find(u => /Schuppen|Stellplatz|Wohnung/.test(u.label)) || units.rows[0]
        const mp = await call(b, 'entitySave', { entity: 'meter_points_immo', values: { name: stamp + ' Zähler', medium_code: 'electricity', meter_class_code: 'electricity_main', point_kind_code: 'physical', measure_mode_code: 'cumulative', unit_id: unit.key, valid_from: '2026-01-01', unit_code: 'kwh' } })
        const key = await call(b, 'entitySave', { entity: 'keys_immo', values: { key_type_code: 'unit_door', key_no: stamp, unit_id: unit.key, status_code: 'in_stock', valid_from: '2026-01-01' } })
        await b.push({ name: 'immo-handover', query: { unit_id: unit.key } }); await b.settle(1500)
        await b.shot('handover-1')
        check(await b.waitFor(`document.body.innerText.includes(${JSON.stringify(unit.label)})`, 5000), 'Übergabe: Wohnung aus der Adresszeile vorbelegt', unit.label)
        noRaw(await body(b, 3000), 'Übergabe')
        // eigener Tag je Lauf (je Wohnung und Art nur eine Übergabe pro Tag erlaubt)
        const day = new Date(Date.UTC(2020, 0, 1) + (Math.floor(Date.now() / 60000) % 2500) * 86400000).toISOString().slice(0, 10)
        await b.fill(T('handover.date'), day)
        await b.click(T('handover.next')); await b.settle(900)
        check((await body(b, 2000)).includes(T('handover.new_room')), 'Übergabe: Schritt Räume')
        await b.fill(T('handover.new_room'), 'Wohnzimmer'); await b.click(T('handover.add_room')); await b.settle(1200)
        const sel = await b.pick(T('handover.condition'), null)
        check(sel === true, 'Übergabe: Zustand des Raums gewählt', String(sel))
        await b.shot('handover-2')
        // Kamera-Eingabe am Raum: capture=environment, Bilder; ein Foto aufnehmen (Datei setzen)
        const cam = await b.ev(`(()=>{const i=document.querySelector('input[data-test^="handover-photo-room-"]');return i?{cap:i.getAttribute('capture'),acc:i.getAttribute('accept')}:null})()`)
        check(cam && cam.cap === 'environment' && /image/.test(cam.acc || ''), 'Übergabe: Kamera-Eingabe am Raum (capture=environment, accept=image)', JSON.stringify(cam))
        const roomPng = path.join(os.tmpdir(), `u4-raum-${Date.now()}.png`)
        fs.writeFileSync(roomPng, Buffer.concat([fs.readFileSync(png), Buffer.from(String(Date.now()))]))   // eigener Inhalt je Lauf, sonst Dublette
        check(await upload(b, 'input[data-test^="handover-photo-room-"]', roomPng), 'Übergabe: Raumfoto gewählt'); await b.settle(600)
        check((await b.ev(`document.querySelectorAll('.u4-hp__img').length`)) >= 1, 'Übergabe: Foto-Vorschau am Raum sichtbar')
        const small2 = await b.ev(SMALL)
        check(small2.length === 0, 'Übergabe (390 px) Räume: alle Bedienelemente mindestens 44 px', small2.join(' | '))
        await b.click(T('handover.next')); await b.settle(900)
        const rf = await b.fill(T('handover.reading'), '12345')
        check(rf === true, 'Übergabe: Zählerstand erfasst', String(rf))
        await b.shot('handover-3')
        await b.click(T('handover.next')); await b.settle(900)
        check((await body(b, 2000)).includes(stamp), 'Übergabe: Schlüssel der Wohnung angezeigt')
        await b.shot('handover-4')
        await b.click(T('handover.next')); await b.settle(1200)
        // Zusammenfassung vor der Unterschrift
        const sum = await b.ev(`document.querySelector('[data-test=handover-summary]')?.innerText || ''`)
        check(/1 von \d+ Räumen/.test(sum) && /1 Zählerstände/.test(sum) && /1 Fotos/.test(sum), 'Übergabe: Zusammenfassung nennt Räume, Zählerstände und Fotos', sum.replace(/\s+/g, ' ').slice(0, 200))
        // Abschließen ist ohne Unterschriften gesperrt
        const lockedBefore = await b.ev(`[...document.querySelectorAll('.u4-ho__nav .v-btn')].some(e=>e.textContent.includes(${JSON.stringify(T('handover.finish'))}) && e.disabled)`)
        check(lockedBefore, 'Übergabe: „Abschließen“ ist ohne Unterschriften gesperrt')
        // Unterschrift mit dem Finger: Mieter und Vermieter
        for (const who of ['tenant', 'landlord']) {
            const rc = await b.ev(`(()=>{const c=document.querySelector('canvas[data-test=handover-pad-${who}]'); c.scrollIntoView({block:'center'}); const r=c.getBoundingClientRect(); return {x:r.left,y:r.top,w:r.width,h:r.height}})()`)
            const pts = [[0.15, 0.6], [0.3, 0.3], [0.45, 0.7], [0.6, 0.3], [0.8, 0.6]].map(([a, c]) => ({ x: rc.x + rc.w * a, y: rc.y + rc.h * c }))
            await b.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [pts[0]] })
            for (const p of pts.slice(1)) await b.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [p] })
            await b.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
            if (who === 'tenant') { const half = await b.ev(`[...document.querySelectorAll('.u4-ho__nav .v-btn')].some(e=>e.textContent.includes(${JSON.stringify(T('handover.finish'))}) && e.disabled)`); check(half, 'Übergabe: mit nur einer Unterschrift bleibt „Abschließen“ gesperrt') }
        }
        await b.shot('handover-5')
        const small5 = await b.ev(SMALL)
        check(small5.length === 0, 'Übergabe (390 px) Unterschrift: alle Bedienelemente mindestens 44 px', small5.join(' | '))
        const done = await b.click(T('handover.finish')); check(done, 'Übergabe: Abschließen'); await b.settle(3000)
        const t = await body(b, 2000)
        check(/gespeichert/.test(t), 'Übergabe: Bestätigung erscheint', t.slice(0, 200).replace(/\n/g, '|'))
        await b.shot('handover-6')
        const q = n => execFileSync(path.join(here, 'devstack.sh'), ['sql', n], { encoding: 'utf8' }).split('\n')[2]?.trim()
        const hid = q('SELECT max(id) FROM handovers_immo')
        check(Number(q(`SELECT coalesce(protocol_document_id, 0) FROM handovers_immo WHERE id = ${hid}`)) > 0, 'Unterschrift ist als Bilddokument am Protokoll gespeichert', 'Übergabe ' + hid)
        check(q(`SELECT document_type_code FROM documents_immo WHERE id = (SELECT protocol_document_id FROM handovers_immo WHERE id = ${hid})`) === 'handover_protocol', 'Das Dokument hat die Art „Übergabeprotokoll“')
        check(Number(q(`SELECT count(*) FROM document_links_immo l JOIN documents_immo d ON d.id = l.document_id WHERE l.entity_type = 'handover' AND l.entity_id = ${hid} AND d.document_type_code = 'photo'`)) >= 1, 'Raumfoto hängt als Beleg am Protokoll')
        check(!(await b.ev('document.documentElement.scrollWidth > window.innerWidth + 2')), 'Übergabe (390 px): ohne seitliche Überbreite')
        check(Number(q(`SELECT count(*) FROM handover_readings_immo WHERE handover_id = ${hid} AND reading_value = 12345`)) >= 1, 'Zählerstand ist am Protokoll gespeichert')
        check(Number(q(`SELECT count(*) FROM handover_items_immo WHERE handover_id = ${hid}`)) >= 1, 'Zustand des Raums ist am Protokoll gespeichert')
        check(Number(q(`SELECT count(*) FROM key_handouts_immo WHERE key_id = ${key.key}`)) >= 1, 'Schlüssel ist ausgegeben (Schlüsselverwaltung)')
        drain(b, 'Übergabe mobil')
        // Weitere Seiten bei 390 Pixel: Überlauf prüfen
        for (const [name, params, query] of [['immo-acquisition', {}, {}], ['immo-finance', {}, { tab: 'loans' }], ['immo-operations', {}, { tab: 'obligations' }], ['immo-prospect', { id: ctx.prospect_id }, { tab: 'calc' }], ['immo-loan', { id: ctx.loan_id }, { tab: 'schedule' }]]) {
            if (params.id === undefined && name !== 'immo-acquisition' && name !== 'immo-finance' && name !== 'immo-operations') continue
            await b.push({ name, params, query }); await b.settle(1500)
            const ov = await b.overflow()
            check(!ov || !ov.length, `390 px: ${name} ohne seitliches Überlaufen`, JSON.stringify(ov).slice(0, 300))
            await b.shot('m-' + name)
        }
        drain(b, 'mobile Seiten')
    } finally { b.close() }
}

// ---------------------------------------------------------------------------------------------------------------
// w2: unabhängige Prüfung – Tilgungsplan-Summen, Objekt im Baum nach der Übernahme, Rechte, Sprache en
const r2 = x => Math.round(x * 100) / 100

S.w2loan = async b => {
    const owner = (await call(b, 'entityList', { entity: 'owners_immo', limit: 1 })).rows[0]
    const title = stamp + ' W2 Darlehen'
    const contract = await call(b, 'entitySave', { entity: 'contracts_immo', values: { contract_type_code: 'loan_in', title, owner_id: Number(owner.key), valid_from: '2024-01-01' } })
    const contract_id = Number(contract.key)
    await call(b, 'saveImmoLoan', { contract_id, loan: { loan_type_code: 'annuity_loan', nominal_amount: 120000, first_instalment_on: '2024-02-01' },
        terms: [{ phase_no: 1, valid_from: '2024-01-01', rate_nominal: 3, interest_method_code: 'thirty_360', repayment_type_code: 'annuity', initial_repayment_pct: 2, is_variable_rate: false, fixed_rate_until: '2034-01-01' }],
        disbursements: [{ disbursed_on: '2024-01-01', amount: 120000 }] })
    const sch = (await call(b, 'getImmoLoanSchedule', { loan_id: contract_id, include_planned: true })).schedule
    const rows = sch.rows
    check(rows.length > 100, 'Tilgungsplan: Raten vorhanden', String(rows.length))
    let prev = 120000, chain_bad = 0, split_bad = 0
    for (const r of rows) {
        if (Math.abs(prev - Number(r.principal) - Number(r.special_repay || 0) - Number(r.balance_after)) > 0.02) chain_bad++
        if (Math.abs(Number(r.interest) + Number(r.principal) - Number(r.instalment)) > 0.02) split_bad++
        prev = Number(r.balance_after)
    }
    check(chain_bad === 0, 'Tilgungsplan: jede Restschuld = vorherige Restschuld minus Tilgung', `Abweichungen ${chain_bad}`)
    check(split_bad === 0, 'Tilgungsplan: Rate = Zinsen + Tilgung in jeder Zeile', `Abweichungen ${split_bad}`)
    const sum = k => r2(rows.reduce((n, r) => n + Number(r[k] || 0), 0))
    check(Math.abs(sum('principal') + sum('special_repay') - 120000) < 0.1 + Math.abs(sch.rounding_difference || 0), 'Tilgungsplan: Summe der Tilgungen = Darlehenssumme 120.000 €', `${sum('principal')} (Rundung ${sch.rounding_difference})`)
    check(Number(rows[rows.length - 1].balance_after) === 0 && sch.fully_repaid, 'Tilgungsplan: letzte Restschuld ist 0 und das Darlehen gilt als getilgt')
    check(Math.abs(sum('interest') - sch.totals.interest) < 0.05 && Math.abs(sum('principal') - sch.totals.principal) < 0.05, 'Tilgungsplan: Summen der Zeilen = Summen der Datenbank', `${sum('interest')}/${sch.totals.interest}`)
    const yr = sch.by_year.reduce((n, y) => n + Number(y.interest), 0)
    check(Math.abs(yr - sch.totals.interest) < 0.05, 'Tilgungsplan: Jahressummen der Zinsen = Gesamtzinsen', `${r2(yr)}/${sch.totals.interest}`)
    // Oberfläche
    await b.push({ name: 'immo-loan', params: { id: contract_id } }); await b.settle(1200)
    check(await b.click(T('loan.tab.schedule')), 'Darlehensakte: Reiter Tilgungsplan'); await b.settle(1800)
    const money = txt => Number(String(txt).replace(/[^\d,-]/g, '').replace(',', '.'))
    const ui_i = money(await b.ev(`document.querySelector('[data-test=sched-total-interest]')?.innerText`))
    const ui_p = money(await b.ev(`document.querySelector('[data-test=sched-total-principal]')?.innerText`))
    check(Math.abs(ui_i - sch.totals.interest) < 0.05, 'Oberfläche zeigt „Zinsen gesamt“ wie die Datenbank', `${ui_i} / ${sch.totals.interest}`)
    check(Math.abs(ui_p - sch.totals.principal) < 0.05, 'Oberfläche zeigt „Tilgung gesamt“ wie die Datenbank', `${ui_p} / ${sch.totals.principal}`)
    check(await b.click(T('sched.view_years')), 'Tilgungsplan: Ansicht „Je Jahr“'); await b.settle(700)
    const ny = await b.ev(`document.querySelectorAll('[data-test=sched-year-table] tbody tr').length`)
    check(ny === sch.by_year.length, 'Jahrestabelle hat je Kalenderjahr eine Zeile', `${ny} / ${sch.by_year.length}`)
    const first = await b.ev(`[...document.querySelectorAll('[data-test=sched-year-table] tbody tr:first-child td')].map(e=>e.innerText)`)
    check(first[0] === String(sch.by_year[0].year) && Math.abs(money(first[1]) - sch.by_year[0].interest) < 0.05, 'Jahrestabelle: erstes Jahr mit Zinsen wie in der Datenbank', JSON.stringify(first))
    await b.shot('w2-loan-years')
    // Restschuld zum Stichtag
    const bal = await call(b, 'getImmoLoanBalance', { loan_id: contract_id, on: '2030-06-30' })
    const row = rows.filter(r => r.due_on <= '2030-06-30').pop()
    check(Math.abs(Number(bal.balance.balance) - Number(row.balance_after)) < 0.05, 'Restschuld zum Stichtag 30.6.2030 = Restschuld der letzten Rate davor', `${bal.balance.balance} / ${row.balance_after}`)
    drain(b, 'Tilgungsplan')
}

S.w2tree = async b => {
    let pid = ctx.prospect_id
    const p = pid ? await call(b, 'entityGet', { entity: 'prospects_immo', id: pid }) : { values: {} }
    if (p.values?.status_code !== 'converted') { const l = await call(b, 'entityList', { entity: 'prospects_immo', filter: [{ column: 'status_code', op: 'eq', value: 'converted' }], sort: [{ column: 'id', dir: 'desc' }], limit: 1 }); pid = l.rows[0]?.key }
    const pr = await call(b, 'entityGet', { entity: 'prospects_immo', id: pid })
    const acq = await call(b, 'getImmoAcquisition', { acquisition_id: Number(pr.values.acquisition_id) })
    const bid = acq.objects?.find(o => o.building_id)?.building_id
    check(!!acq.objects?.find(o => o.plot_id), 'Übernahme hat auch das Grundstück angelegt')
    check(!!bid, 'Übernommener Kandidat hat ein Gebäude im Bestand', JSON.stringify(acq.objects || []).slice(0, 160))
    const bd = await call(b, 'entityGet', { entity: 'buildings_immo', id: Number(bid) })
    check(/Musterstrasse 1/.test(bd.values?.street || '') && bd.values?.city === 'Strausberg', 'Gebäude trägt Straße und Ort aus dem Kandidaten', `${bd.values?.street} ${bd.values?.city}`)
    await b.push({ name: 'immo-prospect', params: { id: pid }, query: { tab: 'closing' } }); await b.settle(1500)
    check(await b.click(T('close.open_building')), 'Abschluss: „Gebäude öffnen“ führt zum Objekt'); await b.settle(1500)
    const r = await b.route()
    check(r.name === 'immo-building' && r.path.endsWith('/' + bid), 'Link landet auf der Gebäudeseite des neuen Objekts', JSON.stringify(r))
    // im Objektbaum: Suchtext des Gebäudes (Haus unter seinem Eigentümer)
    await b.push({ name: 'immo-objects' }); await b.settle(1800)
    let found = false
    for (let i = 0; i < 8 && !found; i++) {
        found = await b.ev(`[...document.querySelectorAll('.immo-node__label')].some(e=>e.textContent.trim()===${JSON.stringify(bd.label || bd.values.name)})`)
        // den nächsten zugeklappten Knoten des Baums öffnen (Eigentümer, dann Grundstück, dann Haus), ohne die Kopfmenüs anzufassen
        if (!found) await b.ev(`(()=>{const li=[...document.querySelectorAll('li.immo-node[aria-expanded=false]')].find(x=>x.querySelector('.immo-node__label'));const btn=li&&li.querySelector('.immo-node__row .v-btn');if(btn){btn.click();return true}return false})()`)
        await sleep(900)
    }
    check(found, 'Neues Gebäude steht im Objektbaum', bd.label)
    await b.shot('w2-object-tree')
    drain(b, 'Objekt im Baum')
}

S.w2rights = async b => {
    await b.push({ name: 'immo-finance', query: { tab: 'loans' } }); await b.settle(1500)
    const has_btn = await b.ev(`[...document.querySelectorAll('.v-btn')].some(e=>e.textContent.includes(${JSON.stringify(T('loan.create'))}) && !e.disabled)`)
    check(has_btn, 'Mit Schreibrecht ist „Neues Darlehen“ bedienbar')
    await b.ev(`(()=>{const s=document.querySelector('#app').__vue_app__.config.globalProperties.$pinia._s.get('immoStore');s.boot.permissions.actions=s.boot.permissions.actions.filter(a=>/\.(read|view)$/.test(a))})()`)
    await b.settle(800)
    const still = await b.ev(`[...document.querySelectorAll('.v-btn')].some(e=>e.textContent.includes(${JSON.stringify(T('loan.create'))}) && !e.disabled)`)
    check(!still, 'Ohne Recht ist „Neues Darlehen“ gesperrt oder ausgeblendet')
    await b.push({ name: 'immo-acquisition' }); await b.settle(1200)
    const acq = await b.ev(`[...document.querySelectorAll('.v-btn')].some(e=>e.textContent.includes(${JSON.stringify(T('acq.create'))}) && !e.disabled)`)
    check(!acq, 'Ohne Recht ist „Neuer Kandidat“ gesperrt oder ausgeblendet')
    drain(b, 'Rechte')
}

S.w2en = async b => {
    LANG = 'en'
    try {
        await b.push({ name: 'immo-finance', query: { tab: 'loans' } }); await b.settle(1200)
        await b.ev(`document.querySelector('#app').__vue_app__.config.globalProperties.$i18n.locale='en'`); await b.settle(900)
        const t = await body(b, 6000)
        const left = ['Restschuld', 'Zinsbindung', 'Neues Darlehen', 'Gesamtschuld'].filter(x => new RegExp('(^|[^A-Za-z])' + x).test(t))
        check(left.length === 0, 'Sprache en: Darlehensseite ohne deutsche Bedienwörter', left.join(', ') + ' … ' + t.slice(0, 120).replace(/\n/g, '|'))
        await b.shot('w2-en-finance')
        for (const [name, query] of [['immo-acquisition', {}], ['immo-operations', { tab: 'obligations' }]]) {
            await b.push({ name, query }); await b.settle(1200)
            const tx = await body(b, 6000)
            noRaw(tx, 'en ' + name)
            const de = ['Kandidat', 'Pflichten', 'Erledigt', 'Fällig'].filter(x => tx.includes(x))
            check(de.length === 0, `Sprache en: ${name} ohne deutsche Bedienwörter`, de.join(', '))
        }
        drain(b, 'Sprache en')
    } finally { LANG = 'de'; await b.ev(`document.querySelector('#app').__vue_app__.config.globalProperties.$i18n.locale='de'`).catch(() => {}) }
}

const order = ['pages', 'candidate', 'calc', 'offer', 'convert', 'loan', 'tax', 'obligation', 'recommendation', 'diligence', 'compare', 'split', 'operations', 'w2loan', 'w2tree', 'w2rights', 'w2en']
const b = await launch()
const t0 = Date.now()
try {
    await setup(b)
    await b.goto('/')
    for (const name of order) {
        if (only && !only.includes(name)) continue
        console.log(`--- ${name}`)
        try { await S[name](b) } catch (e) { fail(`${name}: Abbruch`, e.message.slice(0, 300)); await b.shot('abbruch-' + name).catch(() => {}) }
        await b.closeDialogs().catch(() => {})
    }
} finally { b.close() }
if (!only || only.includes('handover')) { console.log('--- handover (390 px)'); try { await handover() } catch (e) { fail('handover: Abbruch', e.message.slice(0, 300)) } }
console.log(`\nErgebnis: ${checks - failures} von ${checks} Prüfungen bestanden, ${failures} Fehler, ${Math.round((Date.now() - t0) / 1000)} s`)
if (failures) console.log('Fehlgeschlagen:\n  ' + report.join('\n  '))
process.exit(failures ? 1 : 0)
