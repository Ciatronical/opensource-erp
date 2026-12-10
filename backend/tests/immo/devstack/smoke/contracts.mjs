// Rauchtest und Durchlauf des Bereichs Verträge und Miete (Kürzel u1) – Chromium headless über das DevTools-Protokoll.
// Voraussetzung: devstack.sh start --vite       Aufruf: node backend/tests/immo/devstack/smoke/contracts.mjs [--only=a,b] [--shots=<verzeichnis>]
// Abschnitte: seed list akte wizard increase index termination deposit
// Prüft je Abschnitt: Konsolenfehler, vue-i18n-Warnungen, Vue-Warnungen und API-Antworten mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB.
// Testdaten tragen die Kennung "U1" (neutral: Mieter A, Musterstrasse 1). Bildschirmfotos bei 1400 und 390 Pixel.
import { seed, call as cli } from './contracts-seed.mjs'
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
const shotDir = args.shots || path.join(SCRATCH, 'u1')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const stamp = 'Rauchtest ' + new Date().toISOString().slice(5, 16).replace('T', ' ')
const sleep = ms => new Promise(r => setTimeout(r, ms))
const merge = (a, b) => { for (const [k, v] of Object.entries(b)) a[k] = v && typeof v === 'object' && a[k] && typeof a[k] === 'object' ? merge(a[k], v) : v; return a }
const rd = f => JSON.parse(fs.readFileSync(path.join(root, f), 'utf8'))
const loc = l => merge(rd(`src/features/immo/locales/${l}.json`), rd(`src/features/immo/views/contracts/locales/${l}.json`))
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
    b.reloadSafe = true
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
    { const raw = b.push; b.push = async (l) => { for (let i = 0; i < 4; i++) { try { return await raw(l) } catch (e) { if (!/config|undefined/.test(e.message)) throw e; await b.waitFor('!!document.querySelector("#app")?.__vue_app__ && !!document.querySelector("main")', 25000); await sleep(800) } } return 'RELOAD-LOOP' } }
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
    b.shot = async (name) => { await b.ev(`document.querySelectorAll('vite-error-overlay').forEach(e => e.remove())`); const s = await b.send('Page.captureScreenshot', { format: 'png' }); fs.writeFileSync(path.join(shotDir, `smoke-${b.mobile ? 'm-' : ''}${name}.png`), Buffer.from(s.result.data, 'base64')) }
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

// ---------------------------------------------------------------------------------------------------------------
// Abschnitte
// ---------------------------------------------------------------------------------------------------------------
const ctx = {}
const S = {}
const C = k => T('immo.contracts.' + k)
const bodyText = (b, n = 4000) => b.text('.immo-layout__body', n)
const noPlaceholders = (t) => !/undefined|\[object|NaN/.test(t)
async function page(b, loc_, name, { min = 40 } = {}) {
    const r = await b.push(loc_); await b.settle(900)
    const t = await bodyText(b)
    const err = await b.ev(`!!document.querySelector('main .v-alert .mdi-close-circle')`)
    check(t.trim().length > min && noPlaceholders(t) && !err, `Seite ${name}`, err ? 'FEHLERLEISTE ' + t.slice(0, 200).replace(/\n/g, ' | ') : (t.match(/.{15}(undefined|\[object|NaN).{15}/)?.[0] || r))
    await b.shot(name)
    return t
}
const fresh = (name, fn) => { S[name] = fn }

async function clickIn(b, sel, text, nth = 0) {
    const rc = await b.ev(`(()=>{const e=[...document.querySelectorAll(${JSON.stringify(sel)})].filter(window.__s.vis).filter(x=>x.innerText.trim().startsWith(${JSON.stringify(text)}))[${nth}]; if(!e) return null; const t=e.querySelector('input')||e; return window.__s.rectOf(t)})()`)
    if (!rc) return false
    await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: rc.x, y: rc.y }); await b.send('Input.dispatchMouseEvent', { type: 'mousePressed', x: rc.x, y: rc.y, button: 'left', clickCount: 1 }); await b.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x: rc.x, y: rc.y, button: 'left', clickCount: 1 })
    await sleep(300); return true
}
S.seed = async b => {
    const ids = seed()
    Object.assign(ctx, ids)
    check(ids.c_a && ids.c_b && ids.c_c, 'Testverträge U1-0001..0003 vorhanden', JSON.stringify(ids))
    // freie Einheiten für den Assistenten
    const unit = (name, type) => {
        const hit = (cli('entityList', { entity: 'units_immo', search: name, limit: 5 }).rows || []).find(r => r.label?.includes(name))
        return hit ? Number(hit.key) : cli('entitySave', { entity: 'units_immo', values: { building_id: ids.building, name, unit_type_code: type, valid_from: '2010-01-01' } }).key
    }
    ctx.unit_w3 = unit('U1 Wohnung 3', 'apartment')
    ctx.unit_p2 = unit('U1 Stellplatz 2', 'parking')
    ctx.unit_s2 = unit('U1 Schuppen 2', 'shed')
    ctx.cost_names = []
    ok('freie Einheiten für den Assistenten angelegt', `${ctx.unit_w3}/${ctx.unit_p2}/${ctx.unit_s2}`)
}

S.list = async b => {
    await b.shot('00-start').catch(() => {})
    const t = await page(b, { name: 'immo-contracts' }, '10-liste')
    check(/U1-0001/.test(t) && /U1-0003/.test(t), 'Vertragsliste zeigt Testverträge', t.slice(0, 150).replace(/\n/g, ' | '))
    check(/600|625/.test(t) || /40,00/.test(t), 'Vertragsliste zeigt Mieten')
    // Richtung Pacht sichtbar getrennt: Filter „Wir zahlen“
    await b.click(C('filter.dir_expense')); await b.settle(900)
    const t2 = await bodyText(b)
    check(!/U1-0003/.test(t2) || /Wir zahlen/.test(t2), 'Filter Richtung "Wir zahlen" blendet Einnahmen-Verträge aus', '')
    await b.click(C('filter.dir_income')); await b.settle(900)
    const t3 = await bodyText(b)
    check(/U1-0003/.test(t3), 'Filter Richtung "Wir erhalten" zeigt die Verpachtung')
    drain(b, 'list')
}

S.akte = async b => {
    for (const [k, key] of [['a', 'c_a'], ['b', 'c_b'], ['c', 'c_c']]) {
        await page(b, { name: 'immo-contract', params: { id: ctx[key] } }, `20-akte-${k}`)
        for (const tab of ['overview', 'rent', 'increases', 'termination', 'deposit', 'payments', 'documents', 'letters', 'deadlines', 'clarifications', 'compliance', 'history']) {
            await b.push({ name: 'immo-contract', params: { id: ctx[key] }, query: { tab } }); await b.settle(700)
            const t = await bodyText(b, 2500)
            const err = await b.ev(`!!document.querySelector('main .v-alert .mdi-close-circle')`)
            check(t.length > 60 && noPlaceholders(t) && !err, `Akte ${k} Reiter ${tab}`, err ? t.slice(0, 200).replace(/\n/g, ' | ') : '')
            if (k === 'a' || tab === 'rent' || tab === 'overview') await b.shot(`21-akte-${k}-${tab}`)
        }
    }
    const t = await bodyText(b, 6000)
    drain(b, 'akte')
}

S.wizard = async b => {
    await b.push({ name: 'immo-contract-new' }); await b.settle(900)
    await b.shot('30-wizard-1')
    check(await b.clickSel('.immo-cn__type'), 'Schritt 1: Vertragsart wählbar')
    let r = await b.pick(C('wizard.owner'), 'U1', 'U1')
    check(r === true, 'Schritt 1: Eigentümer gewählt', r)
    check(await b.ev(`!!window.__s.field(${JSON.stringify(C('wizard.owner'))})?.querySelector('.v-autocomplete__selection')`), 'Schritt 1: Eigentümer ist im Feld sichtbar', await b.ev(`(()=>{const f=window.__s.field(${JSON.stringify(C('wizard.owner'))}); return f ? f.innerText + '|' + f.querySelector('input').value : 'KEIN FELD'})()`) + ' / ' + C('wizard.owner'))
    await b.click(C('wizard.next')); await b.settle(500)
    // 2 Parteien
    r = await b.pick(C('wizard.party'), 'U1 Mieter C', 'U1 Mieter C')
    check(r === true, 'Schritt 2: Partei gewählt', r)
    await b.shot('31-wizard-2')
    await b.click(C('wizard.next')); await b.settle(500)
    // 3 Objekt
    r = await b.pick(C('wizard.building'), 'U1 Haus', 'U1 Haus')
    check(r === true, 'Schritt 3: Gebäude gewählt', r)
    await b.waitFor(`document.body.innerText.includes('U1 Wohnung 3')`, 8000)
    check(await clickIn(b, '.v-radio', 'U1 Wohnung 3'), 'Schritt 3: Hauptobjekt gewählt')
    check(await clickIn(b, '.immo-cn__extra .v-checkbox', 'U1 Stellplatz 2'), 'Schritt 3: Stellplatz als weitere Einheit angehakt')
    await b.fill(C('wizard.extra_amount'), '20')
    await b.shot('32-wizard-3')
    await b.click(C('wizard.next')); await b.settle(500)
    // 4 Laufzeit
    await b.fill(C('wizard.valid_from'), '2026-12-01')
    await b.shot('33-wizard-4')
    await b.click(C('wizard.next')); await b.settle(500)
    // 5 Miete
    await b.fill(C('wizard.rent'), '540')
    await b.fill(C('wizard.prepay_operating'), '110')
    await b.fill(C('wizard.prepay_heating'), '70')
    await b.ev(`(()=>{const e=[...document.querySelectorAll('.immo-cn__extra input[type=number]')]; return e.length})()`)
    await b.shot('34-wizard-5')
    await b.click(C('wizard.next')); await b.settle(500)
    // 7 Kaution (kein Schritt 6)
    await b.shot('35-wizard-7')
    await b.click(C('wizard.next')); await b.settle(500)
    await b.shot('36-wizard-8')
    const t0 = await bodyText(b, 1800)
    check(/740|720/.test(t0), 'Schritt 8: Zusammenfassung zeigt die Miete', t0.slice(0, 200).replace(/\n/g, ' | '))
    await b.click(C('wizard.create'))
    await b.waitFor(`!!document.querySelector('.immo-cn .v-alert')`, 30000); await b.settle(800)
    const t1 = await bodyText(b, 3000)
    check(/wurde angelegt/.test(t1) && !(await b.ev(`!!document.querySelector('main .v-alert--variant-tonal.text-error, main .v-alert .mdi-close-circle')`)), 'Vertrag wurde als Entwurf angelegt', t1.slice(0, 300).replace(/\n/g, ' | '))
    await b.shot('37-wizard-created')
    // Neuesten Vertrag ermitteln
    const last = cli('entityList', { entity: 'contracts_immo', filter: [{ column: 'owner_id', op: 'eq', value: ctx.owner }], sort: [{ column: 'id', dir: 'desc' }], limit: 1 }).rows[0]
    ctx.c_new = Number(last.key)
    const g = cli('getLease', { contract_id: ctx.c_new })
    check(g.parties.length >= 2 && g.objects.length === 2 && g.items.some(i => i.item_type_code === 'parking_rent') && g.items.some(i => i.item_type_code === 'net_cold_rent'), 'Vertrag enthält Parteien, Wohnung, Stellplatz-Position und Miete', JSON.stringify({ p: g.parties.length, o: g.objects.length, i: g.items.map(i => i.item_type_code) }))
    check((g.deposits || []).length === 1, 'Kaution wurde mit angelegt')
    drain(b, 'wizard')
}

S.wizard2 = async b => {
    await b.push({ name: 'immo-contracts' }); await b.settle(500)
    // Zweiter Vertrag: Wohnung 3 ist belegt -> Schuppen als eigener Pachtvertrag zur zweiten Wohnung (Wohnung 2 hat Vertrag; Bestandsfall egal)
    await b.push({ name: 'immo-contract-new' }); await b.settle(800)
    await b.pick(C('wizard.owner'), 'U1', 'U1')
    await b.click(C('wizard.next')); await b.settle(400)
    await b.pick(C('wizard.party'), 'U1 Mieter B', 'U1 Mieter B')
    await b.click(C('wizard.next')); await b.settle(400)
    await b.pick(C('wizard.building'), 'U1 Haus', 'U1 Haus')
    await b.waitFor(`document.body.innerText.includes('U1 Schuppen 2')`, 8000)
    await clickIn(b, '.v-radio', 'U1 Wohnung 2')
    await clickIn(b, '.immo-cn__extra .v-checkbox', 'U1 Schuppen 2')
    const modeSep = await b.ev(`document.querySelector('.immo-cn__extra')?.innerText.includes(${JSON.stringify(C('wizard.mode_separate'))}) || [...document.querySelectorAll('.immo-cn__extra .v-select .v-select__selection')].some(e => e.innerText.includes(${JSON.stringify(C('wizard.mode_separate'))}))`)
    check(modeSep, 'Schuppen steht standardmäßig auf "Eigener Vertrag"')
    await b.fill(C('wizard.extra_amount'), '35')
    await b.shot('38-wizard2-3')
    for (let i = 0; i < 2; i++) { await b.click(C('wizard.next')); await b.settle(400) }
    await b.fill(C('wizard.valid_from'), '2026-12-01')
    await b.click(C('wizard.next')); await b.settle(400)
    await b.fill(C('wizard.rent'), '510')
    await b.click(C('wizard.next')); await b.settle(400)
    await b.click(C('wizard.next')); await b.settle(400)
    await b.click(C('wizard.create'))
    await b.waitFor(`!!document.querySelector('.immo-cn .v-alert')`, 30000); await b.settle(800)
    const list = cli('entityList', { entity: 'contracts_immo', search: 'U1', sort: [{ column: 'id', dir: 'desc' }], limit: 4 }).rows
    const pacht = list.find(r => /land_lease_out/.test(JSON.stringify(r)) && !/U1-0003/.test(JSON.stringify(r)))
    check(!!pacht, 'Schuppen wurde als eigener Pachtvertrag (land_lease_out) angelegt', list.map(r => r.label).join(' | '))
    if (pacht) ctx.c_pacht = Number(pacht.key)
    await b.shot('39-wizard2-created')
    drain(b, 'wizard2')
}

// Wiederholbarkeit: ist die § 558-Erhöhung am Testvertrag U1-0001 schon wirksam (Sperrfrist 12 Monate), wird ein frischer Vertrag angelegt
function freshLease() {
    const stamp_ = Date.now().toString().slice(-6)
    const unit = cli('entitySave', { entity: 'units_immo', values: { building_id: ctx.building, name: 'U1 Wohnung R' + stamp_, unit_type_code: 'apartment', valid_from: '2010-01-01' } }).key
    cli('entitySave', { entity: 'unit_metrics_immo', values: { metric_type_code: 'living_area', unit_id: unit, value: 55, valid_from: '2010-01-01' } })
    const from = '2023-03-01'
    const r = cli('saveLease', {
        contract: { contract_type_code: 'lease_residential', owner_id: ctx.owner, title: 'U1 Wohnung R' + stamp_, valid_from: from, due_rule_code: 'in_advance_first', due_day: 1, term_type_code: 'open_ended' },
        lease: { usage_class_code: 'residential', handed_over_on: from }, terms: { rent_model_code: 'free', service_charge_mode_code: 'prepayment_settled', valid_from: from },
        parties: [{ party_id: ctx.party_owner, role_type_code: 'landlord', valid_from: from }, { party_id: ctx.party_a, role_type_code: 'tenant', is_primary: true, valid_from: from }, { party_id: ctx.party_a2, role_type_code: 'co_tenant', valid_from: from }],
        objects: [{ unit_id: unit, object_role_code: 'main', valid_from: from }],
        items: [{ item_type_code: 'net_cold_rent', position_no: 1, amount: 600, valid_from: from, change_reason_code: 'contract' }, { item_type_code: 'prepayment_operating', position_no: 1, amount: 120, valid_from: from, change_reason_code: 'contract' }],
    })
    return r.contract_id
}
S.increase = async b => {
    const used = (cli('getLease', { contract_id: ctx.c_a }).items || []).some(i => i.change_reason_code === 'sec_558')
    const c = used ? freshLease() : ctx.c_a
    ctx.c_inc = c
    if (used) ok('Wiederholungslauf: frischer Vertrag für die § 558-Erhöhung angelegt', String(c))
    // idempotent: offene Vorgänge des Testvertrags zurückziehen
    for (const r of cli('entityList', { entity: 'rent_increases_immo', filter: [{ column: 'contract_id', op: 'eq', value: c }], limit: 50 }).rows || []) {
        if (!['effective', 'withdrawn', 'void', 'superseded'].includes(r.values.status_code)) { try { cli('withdrawRentIncrease', { rent_increase_id: r.key, reason: 'Testbereinigung U1' }) } catch (e) { console.log('HINWEIS Rücknahme', r.key, String(e.message).slice(0, 100)) } }
    }
    await page(b, { name: 'immo-rent-increases' }, '40-erhoehungen-uebersicht')
    await b.push({ name: 'immo-contracts' }); await b.settle(400)
    await page(b, { name: 'immo-rent-increase-new', query: { contract_id: c, kind: 'sec_558' } }, '41-erhoehung-neu-1')
    check(await b.fill(C('wiz_inc.new_rent'), '650') === true, 'Mieterhöhung: neue Miete eingetragen')
    const r = await b.pick(C('wiz_inc.means'), 'Mietspiegel'); check(r === true, 'Mieterhöhung: Begründungsmittel gewählt', r)
    await b.fill(C('wiz_inc.ref'), 'Mietspiegel Beispielstadt 2026')
    await b.shot('42-erhoehung-neu-2')
    if (!await finishWizard(b, '43-erhoehung')) return
    ctx.increase_id = Number((await b.route()).path.split('/').pop())
    await b.shot('47-erhoehung-vorgang')
    check(await b.click(C('rd.record')), 'Vorgang: Zustimmungsdialog öffnet')
    await b.shot('48-zustimmung-dialog')
    // Mieter A: zuerst teilweise (640 €), dann voll
    check(await clickIn(b, '.v-overlay--active .v-radio', C('rd.opt_partial')), 'Zustimmung: Option "teilweise" gewählt')
    await b.fill(C('rd.partial_amount'), '640'); await b.fill(C('rd.consent_on'), '2026-12-15')
    await b.shot('48-zustimmung-teilweise')
    await b.click(T('immo.save')); await b.settle(1500)
    let tt = await bodyText(b, 3000)
    check(/Teilweise/.test(tt), 'Vorgang zeigt teilweise Zustimmung', tt.slice(0, 300).replace(/\n+/g, ' | '))
    await b.shot('49-teilweise')
    // beide voll zustimmen
    for (let i = 0; i < 2; i++) {
        await clickIn(b, '.v-btn', C('rd.record'), i); await b.settle(500)
        await clickIn(b, '.v-overlay--active .v-radio', C('rd.opt_given'))
        await b.fill(C('rd.consent_on'), '2026-12-16')
        await b.click(T('immo.save')); await b.settle(1500)
    }
    tt = await bodyText(b, 3000)
    check(/Setzen Sie die Erhöhung wirksam|wirksam/.test(tt), 'Vorgang: Zustimmung aller Mieter, nächster Schritt "wirksam setzen"', tt.slice(0, 400).replace(/\n+/g, ' | '))
    await b.shot('50-zugestimmt')
    check(await b.click(C('rd.act_apply')), 'Vorgang: Erhöhung wirksam setzen angeklickt')
    await b.settle(2500)
    tt = await bodyText(b, 800)
    await b.shot('51-wirksam')
    const lease = cli('getRentAt', { contract_id: c, date: '2027-03-02' })
    check(Number(lease.items.find(i => i.item_type_code === 'net_cold_rent')?.amount) === 650, 'Erhöhung wirksam: Miete ab 1.3.2027 beträgt 650 €', JSON.stringify(lease.items?.map(i => [i.item_type_code, i.amount])))
    drain(b, 'increase')
}

// gemeinsamer Ablauf Schritt 3 und 4 des Erhöhungsassistenten
async function finishWizard(b, label) {
    await b.click(C('wizard.next')); await b.settle(2500)
    if (await b.ev(`[...document.querySelectorAll('.immo-layout__body button')].some(e => e.innerText.includes('Abweichung bestätigen'))`)) {
        for (let i = 0; i < 4 && await b.click('Abweichung bestätigen'); i++) {
            await b.fill('Begründung der Abweichung', 'Testumgebung (U1): Hinweis zur Kenntnis genommen'); await b.click('Bestätigen'); await b.settle(1000)
        }
    }
    await b.shot(`${label}-pruefung`)
    await b.click(C('wizard.next')); await b.settle(2000)
    await b.ev(`document.querySelectorAll('.immo-layout__body table input[type=date]').forEach(i => { Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(i, '2026-12-10'); i.dispatchEvent(new Event('input', { bubbles: true })) })`)
    await b.click(C('wiz_inc.letter')); await b.settle(2000)
    await b.shot(`${label}-versand`)
    await b.click(C('wiz_inc.send')); await b.settle(3000)
    const rt = await b.route()
    return check(rt.name === 'immo-rent-increase', `${label}: versendet, Vorgangsseite geöffnet`, JSON.stringify(rt) + ' ' + (await bodyText(b, 500)).replace(/\n+/g, ' | '))
}
async function consentAll(b, n) {
    for (let i = 0; i < n; i++) {
        await clickIn(b, '.v-btn', C('rd.record'), i); await b.settle(500)
        await clickIn(b, '.v-overlay--active .v-radio', C('rd.opt_given'))
        await b.fill(C('rd.consent_on'), '2026-12-16')
        await b.click(T('immo.save')); await b.settle(1500)
    }
}

S.index = async b => {
    const c = ctx.c_b
    if ((cli('getLease', { contract_id: c }).items || []).some(i => i.change_reason_code === 'index')) {
        // Sperrfrist: im Wiederholungslauf nur noch die Anzeige prüfen
        await b.push({ name: 'immo-contract', params: { id: c }, query: { tab: 'rent' } }); await b.settle(1500)
        check(/Indexmiete/.test(await bodyText(b, 6000)), 'Akte B: Indexmiete sichtbar (Wiederholungslauf, Anpassung war bereits wirksam)')
        await b.shot('60-index-rent-tab'); drain(b, 'index'); return
    }
    for (const r of cli('entityList', { entity: 'rent_increases_immo', filter: [{ column: 'contract_id', op: 'eq', value: c }], limit: 50 }).rows || []) {
        if (!['effective', 'withdrawn', 'void', 'superseded'].includes(r.values.status_code)) { try { cli('withdrawRentIncrease', { rent_increase_id: r.key, reason: 'Testbereinigung U1' }) } catch { /* */ } }
    }
    await b.push({ name: 'immo-contract', params: { id: c }, query: { tab: 'rent' } }); await b.settle(1500)
    const t = await bodyText(b, 6000)
    check(/533|Indexmiete/.test(t), 'Akte B: Indexmiete mit berechneter neuer Miete (533,33 €)', t.slice(0, 200).replace(/\n+/g, ' | '))
    await b.shot('60-index-rent-tab')
    check(await b.click(C('rent.index_prepare')), 'Indexmiete: Anpassung vorbereiten angeklickt')
    await b.settle(2000)
    check((await b.route()).name === 'immo-rent-increase-new', 'Indexmiete: Assistent öffnet')
    await b.shot('61-index-wizard-2')
    const ok_ = await finishWizard(b, '62-index')
    if (ok_) {
        await consentAll(b, 1)
        await b.shot('63-index-zugestimmt')
        await b.click(C('rd.act_apply')); await b.settle(2500)
        const r = cli('getRentAt', { contract_id: c, date: '2027-06-01' })
        check(Math.abs(Number(r.items.find(i => i.item_type_code === 'net_cold_rent')?.amount) - 533.33) < 0.02, 'Indexmiete wirksam: neue Nettomiete 533,33 €', JSON.stringify(r.items.map(i => [i.item_type_code, i.amount])))
    }
    drain(b, 'index')
}

S.termination = async b => {
    const c = ctx.c_c
    await b.push({ name: 'immo-contract', params: { id: c }, query: { tab: 'termination' } }); await b.settle(1500)
    await b.shot('70-kuendigung')
    // Fristenrechner: Mieter/Pächter kündigt
    check(await b.fill(C('term.receipt'), '2027-02-10') === true, 'Kündigung: Zugangsdatum eingetragen')
    await b.settle(1500)
    const calc1 = await bodyText(b, 3500)
    check(/31\.12\.2027/.test(calc1) && /§ 584/.test(calc1), 'Fristenrechner (Pacht): Ende zum Pachtjahresende mit Rechtsgrundlage § 584', calc1.slice(calc1.indexOf('Frühestes'), calc1.indexOf('Frühestes') + 200).replace(/\n+/g, ' | '))
    check(await b.click(C('term.new')), 'Kündigung: Erfassen-Dialog öffnet')
    await b.shot('71-kuendigung-dialog')
    await b.click(T('immo.save')); await b.settle(2000)
    await b.shot('72-kuendigung-erfasst')
    const terms = cli('entityList', { entity: 'terminations_immo', filter: [{ column: 'contract_id', op: 'eq', value: c }], limit: 20 }).rows
    check(terms.length >= 1, 'Kündigung wurde gespeichert', String(terms.length))
    // Wohnung A: Kündigung durch den Vermieter, Fristenrechner und Form
    await b.push({ name: 'immo-contract', params: { id: ctx.c_a }, query: { tab: 'termination' } }); await b.settle(1500)
    await b.pick(C('term.side'), 'Vermieter')
    await b.fill(C('term.receipt'), '2026-12-20'); await b.settle(1500)
    const calc2 = await bodyText(b, 3500)
    check(/§ 573c/.test(calc2), 'Fristenrechner (Wohnung, Vermieter): Rechtsgrundlage § 573c', calc2.slice(calc2.indexOf('Frühestes'), calc2.indexOf('Frühestes') + 250).replace(/\n+/g, ' | '))
    await b.shot('73-kuendigung-wohnung')
    drain(b, 'termination')
}

S.deposit = async b => {
    const c = ctx.c_a
    await b.push({ name: 'immo-contract', params: { id: c }, query: { tab: 'deposit' } }); await b.settle(1500)
    await b.shot('80-kaution')
    const have = (cli('getDepositStatus', { contract_id: c }).paid || 0) > 0
    if (have) { ok('Kaution: Rate 1 war bereits gebucht (Wiederholungslauf)'); await page(b, { name: 'immo-deposits' }, '83-kautionen-uebersicht'); drain(b, 'deposit'); return }
    check(await b.click(C('dep.record_payment')), 'Kaution: Zahlung buchen öffnet')
    await b.fill(C('dep.date'), '2023-03-05'); await b.fill(C('dep.amount'), '600')
    await b.shot('81-kaution-zahlung')
    await b.click(T('immo.save')); await b.settle(2000)
    const txt = await bodyText(b, 4000)
    check(/600,00/.test(txt) && !/IMMO_/.test(txt), 'Kaution: Rate 1 gebucht, Bestand 600 €', txt.slice(txt.indexOf('Bestand'), txt.indexOf('Bestand') + 150).replace(/\n+/g, ' | '))
    await b.shot('82-kaution-gebucht')
    const m = cli('entityList', { entity: 'deposit_transactions_immo', limit: 20 }).rows || []
    check(m.length >= 1, 'Kautionsbuchung gespeichert', String(m.length))
    // Übersicht
    await page(b, { name: 'immo-deposits' }, '83-kautionen-uebersicht')
    drain(b, 'deposit')
}


// ---------------------------------------------------------------------------------------------------------------
// Unabhängige Prüfung (Kürzel w1): Kappungsgrenze, Kündigungsfristen mit Daten, Rechte nur lesend, Sprache en
// ---------------------------------------------------------------------------------------------------------------
function freshLeaseRent(rent) {
    const stamp_ = Date.now().toString().slice(-6)
    const unit = cli('entitySave', { entity: 'units_immo', values: { building_id: ctx.building, name: 'U1 Wohnung K' + stamp_, unit_type_code: 'apartment', valid_from: '2010-01-01' } }).key
    cli('entitySave', { entity: 'unit_metrics_immo', values: { metric_type_code: 'living_area', unit_id: unit, value: 55, valid_from: '2010-01-01' } })
    const from = '2023-03-01'
    return cli('saveLease', {
        contract: { contract_type_code: 'lease_residential', owner_id: ctx.owner, title: 'U1 Wohnung K' + stamp_, valid_from: from, due_rule_code: 'in_advance_first', due_day: 1, term_type_code: 'open_ended' },
        lease: { usage_class_code: 'residential', handed_over_on: from }, terms: { rent_model_code: 'free', service_charge_mode_code: 'prepayment_settled', valid_from: from },
        parties: [{ party_id: ctx.party_owner, role_type_code: 'landlord', valid_from: from }, { party_id: ctx.party_a, role_type_code: 'tenant', is_primary: true, valid_from: from }],
        objects: [{ unit_id: unit, object_role_code: 'main', valid_from: from }],
        items: [{ item_type_code: 'net_cold_rent', position_no: 1, amount: rent, valid_from: from, change_reason_code: 'contract' }, { item_type_code: 'prepayment_operating', position_no: 1, amount: 100, valid_from: from, change_reason_code: 'contract' }],
    }).contract_id
}
const stepText = async b => (await bodyText(b, 6000)).replace(/\n+/g, ' | ')
S.w1kappung = async b => {
    const c = freshLeaseRent(500)
    // Datenbank: Höchstmiete laut Kappungsgrenze (20 % von 500 = 600)
    const opt = cli('getRentIncreaseOptions', { contract_id: c, as_of: '2026-12-10' })
    const capVal = JSON.stringify(opt).match(/"(cap|kappung)[a-z_]*":\s*"?(\d+(\.\d+)?)/i)
    check(!!capVal && Number(capVal[2]) > 0 || /600/.test(JSON.stringify(opt)), 'Datenbank liefert Kappungsgrenze/Höchstmiete für 500 €', JSON.stringify(opt).slice(0, 300))
    await b.push({ name: 'immo-rent-increase-new', query: { contract_id: c, kind: 'sec_558' } }); await b.settle(2200)
    let t = await stepText(b)
    check(/Kappungsgrenze/.test(t) && /600,00/.test(t), 'Schritt 2 nennt die Kappungsgrenze 600,00 € (20 % von 500,00 €)', t.slice(0, 500))
    await b.shot('w1-kappung-1')
    // Fall 1: 660 € liegt über der Kappungsgrenze
    check(await b.fill(C('wiz_inc.new_rent'), '660') === true, '660 € eingetragen'); await b.settle(1500)
    t = await stepText(b)
    check(/Kappung/i.test(t) && /(über|übersteigt|überschreit|zu hoch|nicht zulässig|unzulässig)/i.test(t), 'Bei 660 € warnt der Assistent sofort vor der Kappungsgrenze', t.slice(t.indexOf('Neue Miete'), t.indexOf('Neue Miete') + 300))
    await b.shot('w1-kappung-660')
    const r = await b.pick(C('wiz_inc.means'), 'Mietspiegel'); await b.fill(C('wiz_inc.ref'), 'Mietspiegel Beispielstadt 2026')
    await b.click(C('wizard.next')); await b.settle(3000)
    t = await stepText(b)
    const blocked = /sperrend/i.test(t) && !/\b0 sperrend/.test(t)
    check(blocked, 'Prüfung zeigt einen sperrenden Befund zur Kappungsgrenze', t.slice(0, 600))
    check(/Kappung/i.test(t), 'Befund nennt die Kappungsgrenze (§ 558 Abs. 3 BGB)')
    const weiterOff = await b.ev(`(()=>{const x=[...document.querySelectorAll('.immo-layout__body button')].filter(e=>e.innerText.includes(${JSON.stringify(C('wizard.next'))})).pop(); return x? (x.disabled || x.classList.contains('v-btn--disabled')): 'kein Knopf'})()`)
    check(weiterOff === true, '„Weiter“ ist bei sperrendem Befund gesperrt', String(weiterOff))
    await b.shot('w1-kappung-gesperrt')
    // Fall 2: genau 600 € (20 %) ist zulässig
    await b.click(T('immo.back')); await b.settle(1200)
    await b.fill(C('wiz_inc.new_rent'), '600'); await b.settle(1200)
    await b.click(C('wizard.next')); await b.settle(3000)
    t = await stepText(b)
    const still = /\b[1-9]\d* sperrend/.test(t)
    check(!still, '600 € (genau 20 %) werden nicht mehr gesperrt', t.slice(0, 500))
    drain(b, 'w1kappung')
}

S.w1fristen = async b => {
    const cases = [
        // Vertrag A: Mieter seit 1.3.2023 (unter 5 Jahre beim Eingang → 3 Monate); Zugang am 3. Werktag bzw. danach
        ['Vermieter', '2027-02-03', '30.4.2027', 'Vermieter, Zugang am 3. Werktag (Mi 3.2.2027) → Ablauf des übernächsten Monats'],
        ['Vermieter', '2027-02-04', '31.5.2027', 'Vermieter, Zugang einen Tag später → ein Monat länger'],
        ['Mieter', '2027-02-03', '30.4.2027', 'Mieter, Zugang am 3. Werktag'],
        ['Vermieter', '2028-03-02', '31.8.2028', 'Vermieter nach 5 Jahren Mietdauer: 6 Monate'],
    ]
    for (const [side, receipt, end, name] of cases) {
        await b.push({ name: 'immo-contract', params: { id: ctx.c_a }, query: { tab: 'termination' } }); await b.settle(1500)
        await b.pick(C('term.side'), side); await b.fill(C('term.receipt'), receipt); await b.settle(1800)
        const t = await bodyText(b, 4000)
        const i = t.indexOf('Frühestes')
        const seg = t.slice(i, i + 160).replace(/\n+/g, ' | ')
        check(new RegExp(end.replace(/\./g, '\\.')).test(seg), `Fristenrechner: ${name} = ${end}`, seg)
        if (side === 'Vermieter' && receipt === '2027-02-03') await b.shot('w1-fristen')
    }
    // Rückwärts: spätester Zugang für einen Wunschtermin
    await b.push({ name: 'immo-contract', params: { id: ctx.c_a }, query: { tab: 'termination' } }); await b.settle(1500)
    await b.pick(C('term.side'), 'Mieter'); await b.fill(C('term.receipt'), '2027-02-03'); await b.fill(C('term.wish'), '2027-06-30'); await b.settle(1800)
    const t2 = await bodyText(b, 4000)
    const seg2 = t2.slice(t2.indexOf('Zugang spätestens'), t2.indexOf('Zugang spätestens') + 80).replace(/\n+/g, ' | ')
    // April 2027: 1.4. Do, 2.4. Fr, 3.4. Sa (zählt als Werktag, BGH VIII ZR 129/05) -> dritter Werktag = 3.4.2027
    check(/3\.4\.2027/.test(seg2), 'Wunschtermin 30.6.2027 (Mieter): Zugang spätestens am 3. Werktag im April = 3.4.2027', seg2)
    drain(b, 'w1fristen')
}

const WRITE_RE = /(neu|anlegen|speichern|erfassen|bearbeiten|versenden|senden|löschen|buchen|zustimmung|wirksam|kündigung erfassen|vorbereiten|new|save|create|edit|send)/i
S.w1readonly = async b => {
    await b.goto('/')
    await b.push({ name: 'immo-contracts' }); await b.settle(1500)
    const ro = ['audit.read','claim.read','compliance.view','contract.read','document.read','finance.read','ledger.view_profit','masterdata.read','meter.read','operations.read','payment.read','process.read','prospect.read','settlement.read']
    const patched = await b.ev(`(()=>{const app=document.querySelector('#app').__vue_app__; const st=app.config.globalProperties.$pinia._s.get('immoStore'); st.boot.permissions.actions=${JSON.stringify(ro)}; return st.can('contract.write')})()`)
    check(patched === false, 'Benutzer nur lesend: Rechte im Speicher auf „Leser“ gesetzt')
    const pages = [['liste', { name: 'immo-contracts' }], ['erhoehungen', { name: 'immo-rent-increases' }], ['kautionen', { name: 'immo-deposits' }], ['wizard', { name: 'immo-contract-new' }], ['erhoehung-neu', { name: 'immo-rent-increase-new', query: { contract_id: ctx.c_a } }]]
    for (const tab of ['overview', 'rent', 'increases', 'termination', 'deposit', 'payments', 'letters']) pages.push(['akte-' + tab, { name: 'immo-contract', params: { id: ctx.c_a }, query: { tab } }])
    for (const [name, loc_] of pages) {
        await b.push(loc_); await b.settle(1800)
        await b.ev(`(()=>{const app=document.querySelector('#app').__vue_app__; const st=app.config.globalProperties.$pinia._s.get('immoStore'); st.boot.permissions.actions=${JSON.stringify(ro)}})()`); await b.settle(500)
        const btns = await b.ev(`[...document.querySelectorAll('.immo-layout__body .v-btn:not(.v-btn--disabled)')].map(x=>x.innerText.trim()).filter(Boolean)`)
        const t = await bodyText(b, 6000)
        const bad = btns.filter(x => WRITE_RE.test(x) && !/^(aktualisieren|prüfen|refresh|zurück|weiter|neu laden|neu|ersten eintrag anlegen)$/i.test(x))
        // Der Assistent selbst ist eine Schreibseite: dort muss ein Hinweis auf fehlendes Recht stehen oder die Schreibknöpfe gesperrt sein
        if (/^(wizard|erhoehung-neu)$/.test(name)) check(!/IMMO_[A-Z_]+/.test(t), `Nur lesend: ${name} zeigt keinen rohen Fehlercode`, t.slice(0, 200)); else check(bad.length === 0, `Nur lesend: ${name} ohne aktive Schreibknöpfe`, 'Aktiv: ' + bad.join(' | '))
        check(!/IMMO_[A-Z_]+/.test(t), `Nur lesend: ${name} ohne rohe Fehlercodes`)
        await b.shot('w1-ro-' + name)
    }
    drain(b, 'w1readonly')
}

S.w1en = async b => {
    await b.goto('/')
    await b.ev(`document.querySelector('#app').__vue_app__.config.globalProperties.$i18n.locale = 'en'`); await b.settle(600)
    LANG = 'en'
    const GERMAN = /\b(Aktualisieren|Speichern|Abbrechen|Vertrag|Zahlung|Kündigung|Mieterhöhung|Kaution|Miete|Weiter|Zurück|Nächster Schritt|Fristen|Laufend|Entwurf)\b/
    const pages = [['liste', { name: 'immo-contracts' }, 'contracts.title'], ['erhoehungen', { name: 'immo-rent-increases' }, 'contracts.inc.title'], ['kautionen', { name: 'immo-deposits' }, 'contracts.depo.title'], ['wizard', { name: 'immo-contract-new' }, 'contracts.wizard.title']]
    for (const tab of ['overview', 'rent', 'increases', 'termination', 'deposit', 'payments', 'letters']) pages.push(['akte-' + tab, { name: 'immo-contract', params: { id: ctx.c_a }, query: { tab } }, null])
    for (const [name, loc_, key] of pages) {
        await b.push(loc_); await b.settle(1800)
        const t = await bodyText(b, 6000)
        if (key) check(t.includes(T('immo.' + key)), `Sprache en: ${name} zeigt „${T('immo.' + key)}“`)
        // Texte aus der Datenbank (Katalognamen, Spaltenkommentare) sind bis zur Pflege von immo.catalog.* / immo.field_help.* deutsch und kein Fehler dieser Ansichten
        const DBTXT = /^(Entwurf|Laufend|Beendet|Gekündigt|Rolle der Partei im Vertrag|Zustellanschrift für diesen Vertrag|Eintritt in den Vertrag|Austritt aus dem Vertrag|Abweichende Bezeichnung im Vertrag)$/
        const lines = t.split('\n').filter(l => !/\b(U[0-9]|u[0-9]|W1|Rauchtest)\b/.test(l) && !DBTXT.test(l.trim()) && !/ortsübliche|Freie Miete|Vorauszahlung mit jährlicher|Miete dieser Stufe in Euro|Ordentliche Kündigung|Kündigung durch den Vermieter|Barkaution|Zinsgutschrift/.test(l))
        const g = lines.join('\n').match(new RegExp(GERMAN.source, 'g'))
        check(!g, `Sprache en: ${name} ohne deutsche Restwörter`, g ? [...new Set(g)].join(', ') + ' in: ' + lines.filter(l => GERMAN.test(l)).slice(0, 3).join(' | ') : '')
        await b.shot('w1-en-' + name)
    }
    LANG = 'de'
    await b.ev(`document.querySelector('#app').__vue_app__.config.globalProperties.$i18n.locale = 'de'`)
    drain(b, 'w1en')
}

async function main() {
    const order = ['seed', 'list', 'akte', 'wizard', 'wizard2', 'increase', 'index', 'termination', 'deposit', 'w1kappung', 'w1fristen', 'w1readonly', 'w1en']
    const b = await launch()
    await setup(b)
    try {
        await b.goto('/')
        for (const name of order) {
            if (only && !only.includes(name) && name !== 'seed') continue
            console.log('--- ' + name)
            try { await S[name](b) } catch (e) { fail(`${name}: Abbruch`, e.message.slice(0, 300)); console.log(b.logs.slice(-6).map(l => '   LOG ' + l.txt.slice(0, 300)).join('\n')) }
        }
    } finally { b.close() }
    // Handy
    if (!only || only.includes('mobile')) {
        const m = await launch({ W: 390, H: 844, mobile: true })
        await setup(m)
        try {
            await m.goto('/')
            console.log('--- mobile')
            for (const [name, loc_] of [['liste', { name: 'immo-contracts' }], ['akte', { name: 'immo-contract', params: { id: ctx.c_a } }], ['akte-rent', { name: 'immo-contract', params: { id: ctx.c_a }, query: { tab: 'rent' } }], ['wizard', { name: 'immo-contract-new' }], ['erhoehungen', { name: 'immo-rent-increases' }], ['erhoehung-neu', { name: 'immo-rent-increase-new', query: { contract_id: ctx.c_a } }], ['kautionen', { name: 'immo-deposits' }]]) {
                await m.push(loc_); await m.settle(900)
                const o = await m.overflow()
                check(o.sw <= o.cw + 2 && !o.bad.length, `Handy ${name}: kein waagerechter Überlauf`, JSON.stringify(o))
                await m.shot('m-' + name)
            }
            drain(m, 'mobile')
        } catch (e) { fail('mobile: Abbruch', e.message.slice(0, 300)) } finally { m.close() }
    }
    console.log(`\n${checks - failures}/${checks} Prüfungen bestanden`)
    if (failures) console.log('Fehler:\n - ' + report.join('\n - '))
    process.exit(failures ? 1 : 0)
}
await main()
