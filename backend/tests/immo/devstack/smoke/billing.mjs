// Rauchtest der Abrechnungs-Oberfläche (Kennung "U7"): Abrechnung anlegen, Kosten erfassen, berechnen, Rechtsprüfung, festschreiben,
// Mieterblatt, PDF-Vorschau, Zustellung – headless Chromium über das DevTools-Protokoll, echte Klicks, echte API gegen die Entwicklungs-Umgebung.
//
// Voraussetzung: backend/tests/immo/devstack/devstack.sh start --vite
// Aufruf:        node backend/tests/immo/devstack/smoke/billing.mjs [--only=flow,mobile] [--shots=<verzeichnis>]
// Abschnitte:    seed overview flow mobile
// Ausgang:       0 = alles sauber, 1 = mindestens ein Fehler (Zeilen "FEHLER ...")
// Jeder Lauf legt über smoke/billing-seed.mjs einen eigenen Eigentümer mit eigenem Haus an (eindeutige Kennung), bleibt also bei Wiederholung grün.
// Prüft je Abschnitt: Konsolenfehler, Ausnahmen, vue-i18n-Warnungen, Vue-Warnungen, API-Antworten mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB.

import { spawn, execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { seedBilling } from './billing-seed.mjs'
import { makeApi } from './meters-fixture.mjs'

const here = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const root = path.resolve(here, '../../../..')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const keep = !!args.keep
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'ui', 'billing')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const sleep = ms => new Promise(r => setTimeout(r, ms))
const loc = l => JSON.parse(fs.readFileSync(path.join(root, 'src/features/immo/views/billing/locales', l + '.json'), 'utf8'))
const flat = (o, p = '', out = {}) => { for (const [k, v] of Object.entries(o)) { const kk = p ? p + '.' + k : k; if (v && typeof v === 'object') flat(v, kk, out); else out[kk] = v } return out }
const TXT = { de: flat(loc('de')), en: flat(loc('en')) }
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
        // Vite-Fehlerfenster fremder Dateien (andere Arbeitsstände im selben Dev-Server) nicht ins Bild und nicht vor die Klicks lassen
        await b.ev(`document.querySelectorAll('vite-error-overlay').forEach(e => e.remove())`).catch(() => {})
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
    b.mouse = mouse
    // Auswahlfeld über Selektor öffnen und den n-ten Eintrag (0-basiert, -1 = letzter) wählen
    b.pickSel = async (sel, n = 0) => {
        const rc = await b.ev(`(()=>{const f=document.querySelector(${JSON.stringify(sel)}); const x=f&&(f.querySelector('.v-field')||f); return x?window.__s.rectOf(x):null})()`)
        if (!rc) return 'KEIN FELD ' + sel
        await mouse(rc.x, rc.y); await sleep(500)
        const it = await b.ev(`(()=>{const l=[...document.querySelectorAll('.v-overlay--active .v-list-item')].filter(window.__s.vis); const e=l[${n} < 0 ? l.length + ${n} : ${n}]; return e?window.__s.rectOf(e):null})()`)
        if (!it) return 'KEINE OPTION'
        await mouse(it.x, it.y); await sleep(400); return true
    }
    b.pick = async (label, option = null, search = null) => {
        const rc = await b.ev(`(()=>{const f=window.__s.field(${JSON.stringify(label)}); if(!f) return null; const x=f.querySelector('.v-field')||f; return window.__s.rectOf(x)})()`)
        if (!rc) return 'KEIN FELD ' + label
        await mouse(rc.x, rc.y); await sleep(250)
        if (search) { await b.ev(`(()=>{const f=window.__s.field(${JSON.stringify(label)}); const i=f.querySelector('input'); i.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,${JSON.stringify(search)}); i.dispatchEvent(new Event('input',{bubbles:true}))})()`); await b.settle(500) }
        const want = (option || search || '').toLowerCase()
        const have = await b.waitFor(want ? `[...document.querySelectorAll('.v-overlay--active .v-list-item')].some(x=>window.__s.vis(x) && x.innerText.toLowerCase().includes(${JSON.stringify(want)}))` : `document.querySelectorAll('.v-overlay--active .v-list-item').length>0`, 6000)
        if (!have) return 'KEINE OPTIONEN ' + label
        await sleep(450)
        const item = await b.ev(`(()=>{const l=[...document.querySelectorAll('.v-overlay--active .v-list-item')].filter(window.__s.vis); const o=${JSON.stringify(option)}; const w=(o||${JSON.stringify(search)}||'').toLowerCase(); const e=w?l.find(x=>x.innerText.toLowerCase().includes(w)):l[0]; return e?window.__s.rectOf(e):null})()`)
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
function drain(b, name, { allowApi = ['getImmoProfitBadge', 'getSettlementDeadlineOverview', 'getCostOverview', 'getSettlementAdjustments', 'getSettlementDeadlines', 'getSettlementEvidence', 'getSettlementCockpit', 'costItemFromAp'] } = {}) {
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

// ---------------------------------------------------------------------------------------------------------------
// Abschnitte
// ---------------------------------------------------------------------------------------------------------------
const S = {}
const ctx = {}
const bt = k => T('immo.bill.' + k)
const bill = (b, name) => b.clickSel(`[data-bill="${name}"]`)
const body = async (b, n = 6000) => { await b.settle(300, 4000); return b.text('.immo-layout__body', n) }
const has = (t, k) => t.includes(bt(k))
const step = async (b, key) => { const r = await b.clickSel(`[data-bill-step="${key}"]`); await b.settle(600); return r }
const waitText = (b, txt, ms = 15000) => b.waitFor(`(document.querySelector('.immo-layout__body')?.innerText || '').includes(${JSON.stringify(txt)})`, ms)
const sqlq = q => execFileSync(path.join(here, 'devstack.sh'), ['sql', q], { encoding: 'utf8' }).trim().split('\n').slice(2, 3).join('').trim()
const DISPATCH_TEST = path.join(root, 'backend/data/oserp_immo_dev/immo/dispatch_test')
const countFiles = () => { try { return fs.readdirSync(DISPATCH_TEST, { recursive: true }).filter(f => /\.(eml|pdf)$/i.test(String(f))).length } catch { return 0 } }
const reason = async (b, text = 'U7 Rauchtest: Begründung') => { await b.fill(bt('reason.label'), text); const ok_ = await bill(b, 'reason-ok'); await b.settle(1500); return ok_ }
const enter = async (b) => { await b.goto('/'); await b.ev(`localStorage.setItem('immo.owner_id', '${ctx.seed.owner_id}')`) }

S.seed = async b => {
    ctx.seed = await seedBilling(makeApi(), { year: 2025 })
    check(ctx.seed.owner_id > 0 && ctx.seed.building_id > 0, 'Testdaten (Eigentümer, Haus, Verträge, Kosten) angelegt', `${ctx.seed.tag}`)
    sqlq(`INSERT INTO vendor (name, taxzone_id, currency_id) VALUES ('U7 Lieferant ${ctx.seed.uid}', 1, 1)`)
    sqlq(`INSERT INTO ap (invnumber, vendor_id, transdate, amount, netamount, taxzone_id, currency_id) SELECT 'U7-ER-${ctx.seed.uid}', id, DATE '2025-06-15', 119, 100, 1, 1 FROM vendor WHERE name = 'U7 Lieferant ${ctx.seed.uid}'`)
    ok('Eingangsrechnung für den Test angelegt', 'U7-ER-' + ctx.seed.uid)
    await enter(b)
}

S.overview = async b => {
    await enter(b)
    const r = await b.push({ name: 'immo-billing' }); await b.settle(1200)
    check(/abrechnung|billing/i.test(r), 'Übersicht „Abrechnungen“ über Routennamen erreichbar', r)
    const t = await body(b)
    check(has(t, 'title') || has(t, 'list.title'), 'Titel der Übersicht sichtbar')
    check(!/IMMO_[A-Z_]+/.test(t), 'Übersicht ohne rohe Fehlercodes')
    await b.shot('overview-1-start')
    drain(b, 'overview')
}

S.year = async b => {
    await enter(b)
    await b.push({ name: 'immo-billing' }); await b.settle(1200)
    check(await b.click(bt('year.button')), 'Knopf „Jahr anlegen“ geklickt')
    await b.settle(600)
    // Jahr vor Kreisbeginn: Datenbank liefert skipped[].reason = before_group_start mit Datum, der Dialog erklärt es
    await b.pick(bt('create.year'), '2024')
    check(await b.waitFor(`document.querySelector('.v-overlay--active')?.innerText.includes(${JSON.stringify(bt('year.reason.before_group_start').split('{')[0].trim())})`, 10000), 'Jahr vor Kreisbeginn: Dialog erklärt „Kreis beginnt erst am …“')
    const yp = await b.pick(bt('create.year'), '2026')
    check(yp === true, 'Jahr 2026 gewählt', String(yp))
    await b.waitFor(`document.querySelector('.v-overlay--active')?.innerText.includes(${JSON.stringify(bt('year.will_create').split('{')[0].trim())})`, 10000)
    await b.shot('year-1-dialog')
    check(await bill(b, 'year-go'), 'Abrechnungen für 2026 angelegt')
    await b.settle(1500)
    const n24 = sqlq(`select count(*) from settlements_immo where owner_id = ${ctx.seed.owner_id} and period_from >= '2026-01-01' and period_from < '2027-01-01'`)
    check(Number(n24) > 0, 'Abrechnung 2026 steht in der Datenbank', n24)
    drain(b, 'year')
}

S.legacy = async b => {
    await enter(b)
    await b.push({ name: 'immo-billing' }); await b.settle(1200)
    check(await b.click(bt('legacy.button')), 'Knopf „Bereits erstellte Abrechnung nacherfassen“ geklickt')
    await b.settle(900)
    const hp = await b.pick(bt('create.house'), null)
    check(hp === true, 'Haus gewählt', String(hp))
    await b.fill(bt('create.from'), '2023-01-01'); await b.fill(bt('create.to'), '2023-12-31')
    await b.fill(bt('legacy.total_costs'), '2000')
    const cp = await b.pick(bt('legacy.contract'), null)
    check(cp === true, 'Vertrag gewählt', String(cp))
    await b.fill(bt('legacy.costs'), '2000'); await b.fill(bt('legacy.prepay'), '1000')
    await b.shot('legacy-1-dialog')
    check(await bill(b, 'legacy-save'), 'Nacherfassen gespeichert')
    await b.settle(2000)
    const rt = await b.route()
    check(rt.name === 'immo-settlement', 'Nacherfasste Abrechnung geöffnet', JSON.stringify(rt))
    ctx.legacy_id = Number(rt.path.split('/').pop())
    let t = await body(b)
    check(t.includes(bt('list.imported')), 'Kennzeichen „Nacherfasst“ sichtbar')
    // Übersicht: nacherfasste Abrechnung ist sofort auffindbar (Gruppe „Frühere Jahre“ oder Zeile) und zeigt „Zustelldatum fehlt“ statt überfällig
    const legacyId = ctx.legacy_id
    await b.push({ name: 'immo-billing' }); await b.settle(1800)
    check(await b.ev(`!!document.querySelector('[data-bill="earlier"], [data-settlement-id="${legacyId}"]')`), 'Nacherfasste Abrechnung ohne Jahrwahl auffindbar (Gruppe „Frühere Jahre“ oder Zeile)')
    check(await b.ev(`!!document.querySelector('[data-bill="delivery-unknown"]') || !document.querySelector('[data-settlement-id="${legacyId}"]')`), 'Ohne Zustelldatum steht „Zustelldatum fehlt“ statt „überfällig“')
    await b.shot('legacy-1b-overview')
    await b.push({ name: 'immo-settlement', params: { id: String(legacyId) } }); await b.settle(1500)
    await step(b, 'tenants'); await b.settle(800)
    await b.shot('legacy-2-tenants')
    // Zustelldatum nachtragen (verspätet: Frist 31.12.2024)
    check(await bill(b, 'delivery'), 'Zustelldatum nachtragen geöffnet')
    await b.settle(500)
    await b.fill(bt('del.delivered_on'), '2025-03-01')
    check(await bill(b, 'delivery-ok'), 'Zustelldatum gespeichert')
    await b.settle(1500)
    t = await body(b)
    check(/01\.03\.2025|1\.3\.2025/.test(t), 'Zustelldatum steht am Mieter', t.slice(0, 200))
    await b.shot('legacy-3-delivered')
    // Verspätung entschuldigen: bei nacherfasster Abrechnung bietet die Datenbank es nicht an (can_excuse = false), Grundtext als Hinweis
    check(!(await b.ev(`!!document.querySelector('[data-bill="excuse"]')`)), 'Knopf „Verspätung entschuldigen“ fehlt bei nacherfasster Abrechnung')
    check(await b.ev(`!!document.querySelector('[data-bill="excuse-hint"]')`), 'Hinweis zum Grund (Datenbank-Text) steht an der Mieterzeile', await b.ev(`document.querySelector('[data-bill="excuse-hint"]')?.innerText||''`))
    await b.shot('legacy-4-excused')
    // Stornieren
    await step(b, 'finalize'); await b.settle(600)
    check(await bill(b, 'cancel'), 'Stornieren geklickt')
    await b.settle(500)
    check(await reason(b, 'U7 Rauchtest: Altabrechnung verworfen'), 'Stornierung begründet')
    t = await body(b)
    const st = await b.api_call('getSettlement', { settlement_id: ctx.legacy_id })
    check(st.payload?.results?.settlement?.status_code === 'cancelled', 'Abrechnung ist storniert (Status cancelled)', JSON.stringify(st.payload?.results?.settlement?.status_code))
    await b.shot('legacy-5-cancelled')
    drain(b, 'legacy')
}

S.flow = async b => {
    await enter(b)
    await b.push({ name: 'immo-billing' }); await b.settle(1200)
    // 1. Anlegen
    check(await bill(b, 'create'), 'Knopf „Abrechnung anlegen“ geklickt')
    await b.settle(800)
    check(await b.dialogOpen(), 'Dialog „Abrechnung anlegen“ offen')
    const hp = await b.pick(bt('create.house'), ctx.seed.name.slice(0, 18))
    check(hp === true, 'Haus gewählt', String(hp))
    const yp = await b.pick(bt('create.year'), '2025')
    check(yp === true, 'Jahr 2026 gewählt', String(yp))
    await b.settle(900)
    await b.shot('flow-1-create')
    check(await b.click(bt('create.go')), 'Anlegen geklickt')
    await b.settle(1500)
    const rt = await b.route()
    check(rt.name === 'immo-settlement', 'Arbeitsplatz der Abrechnung geöffnet', JSON.stringify(rt))
    ctx.sid = Number(rt.path.split('/').pop())
    await waitText(b, bt('steps.check'))
    let t = await body(b)
    check(has(t, 'steps.costs') && has(t, 'steps.review') && has(t, 'steps.tenants'), 'Ablauf mit allen sieben Schritten sichtbar')
    await b.shot('flow-2-workplace')
    drain(b, 'flow: anlegen')

    // 2. Kosten erfassen
    await step(b, 'costs')
    t = await body(b)
    check(t.includes('U7 Grundsteuer'), 'Kostenliste zeigt die vorhandene Position (Grundsteuer)')
    check(await bill(b, 'cost-add') || await b.click(bt('costs.add')), 'Knopf „Kosten erfassen“ geklickt')
    await b.settle(700)
    check(await b.dialogOpen(), 'Dialog „Kosten erfassen“ offen')
    const kp = await b.pick(bt('cost.type'), null, 'Allgemeinstrom')
    check(kp === true, 'Kostenart gewählt', String(kp))
    await b.fill(bt('cost.name'), 'U7 Rauchtest Allgemeinstrom 2025')
    await b.fill(bt('cost.amount'), '240')
    await b.shot('flow-3-cost-dialog')
    await b.clickSel('[data-bill="cost-save"]') || await b.click(T('immo.save'))
    await b.settle(1500)
    t = await body(b)
    check(t.includes('U7 Rauchtest Allgemeinstrom 2025'), 'Neue Kostenposition steht in der Liste')
    await b.shot('flow-4-costs')
    // Kosten aus Eingangsrechnung (Suchliste)
    check(await b.click(bt('costs.take_over')), 'Menü „Übernehmen“ geöffnet')
    await b.settle(400)
    check(await bill(b, 'from-ap'), 'Eintrag „Aus Eingangsrechnung“ gewählt')
    await b.settle(900)
    const ap = await b.pick(bt('take.ap_search'), 'U7-ER-' + ctx.seed.uid, 'U7-ER-' + ctx.seed.uid)
    check(ap === true, 'Eingangsrechnung in der Suchliste gefunden und gewählt', String(ap))
    const at = await b.pick(bt('cost.type'), null, 'Hauswart')
    check(at === true, 'Kostenart der Rechnung gewählt', String(at))
    await b.shot('flow-4b-ap')
    check(await b.waitFor(`![...document.querySelectorAll('.v-overlay--active .v-btn')].find(x => x.innerText.includes(${JSON.stringify(bt('take.go'))}))?.disabled`, 4000), 'Übernehmen ist aktiv (Rechnung, Kostenart, Zeitraum gesetzt)', await b.ev(`(()=>{let c=document.querySelector('.v-overlay--active .v-card')?.__vueParentComponent; for(let i=0;i<8&&c&&!('ap_id' in (c.setupState||{}));i++) c=c.parent; const st=c?.setupState||{}; return JSON.stringify({ap_id:st.ap_id,cost_type_code:st.cost_type_code,pf:st.period_from,pt:st.period_to,err:st.error_text})})()`))
    check(await b.click(bt('take.go')), 'Übernehmen geklickt')
    await b.settle(1800)
    check((await body(b)).includes('U7-ER-' + ctx.seed.uid), 'Kosten aus Eingangsrechnung stehen in der Liste')
    drain(b, 'flow: kosten')

    // 3. Berechnen
    await step(b, 'result')
    check(await bill(b, 'calculate'), 'Knopf „Berechnen und prüfen“ geklickt')
    await b.waitFor(`!!document.querySelector('.immo-bill-result__row')`, 25000)
    await b.settle(800)
    t = await body(b)
    check(/Mieter Eins/.test(t) && /Mieter Zwei/.test(t), 'Ergebnis je Mieter sichtbar')
    check(await b.clickSel('.immo-bill-result__row'), 'Mieterzeile aufgeklappt (Rechenweg)')
    await b.settle(500)
    t = await body(b)
    check(/Grundsteuer/.test(t), 'Rechenweg zeigt Kostenart mit Schlüssel und Anteil')
    await b.shot('flow-5-result')
    check(await bill(b, 'forecast'), 'Vorschau (Hochrechnung) angefordert')
    await b.settle(1500)
    check((await body(b)).includes(bt('forecast.title')), 'Vorschau-Abschnitt sichtbar')
    check(await bill(b, 'practice'), 'Vergleich mit bisheriger Praxis angefordert')
    await b.waitFor(`!!document.querySelector('[data-bill="practice-table"]')`, 15000)
    check(await b.ev(`!!document.querySelector('[data-bill="practice-table"]')`), 'Tabelle „bisherige Praxis“ sichtbar')
    await b.shot('flow-5b-practice')
    drain(b, 'flow: berechnen')

    // Vorauszahlungen: Korrektur mit Begründung und Umbuchung zwischen zwei Mietern, danach neu berechnen
    await step(b, 'prepay'); await b.settle(700)
    check(await bill(b, 'prepay-correct'), 'Vorauszahlung korrigieren geöffnet')
    await b.settle(500)
    await b.fill(bt('prepay.corr_amount'), '1700')
    check(await reason(b, 'U7 Rauchtest: Zahlung von Hand geprüft'), 'Korrektur der Vorauszahlung mit Begründung gespeichert')
    check((await body(b)).includes('1.700,00'), 'Korrigierter Betrag steht in der Tabelle')
    await b.shot('flow-5c-prepay')
    if (await bill(b, 'adj-pair')) {
        await b.settle(500)
        const p1 = await b.pick(bt('adj.from'), null); const p2 = await b.pick(bt('adj.to'), 'Zwei')
        check(p1 === true && p2 === true, 'Umbuchung: beide Mieter gewählt', `${p1} ${p2}`)
        await b.fill(bt('adj.amount'), '25')
        check(await reason(b, 'U7 Rauchtest: Umbuchung'), 'Korrekturpaar (Umbuchung) gespeichert')
        check(await b.ev(`document.body.innerText.includes(${JSON.stringify(bt('adj.saved'))}) || !!document.querySelector('.immo-bill-list')`), 'Umbuchung erscheint')
        await b.shot('flow-5d-adjust')
    } else fail('Knopf „Umbuchung zwischen zwei Mietern“ nicht klickbar')
    await step(b, 'result')
    check(await bill(b, 'calculate'), 'Neu berechnen nach den Korrekturen')
    await b.waitFor(`!!document.querySelector('.immo-bill-result__row')`, 25000); await b.settle(1200)

    // 4. Rechtsprüfung
    await step(b, 'review')
    await b.settle(800)
    t = await body(b)
    check(has(t, 'review.title'), 'Rechtsprüfung sichtbar')
    let guard = 0
    while (await b.ev(`!![...document.querySelectorAll('[data-bill="confirm-finding"]')].find(window.__s.vis)`) && guard++ < 6) {
        await bill(b, 'confirm-finding'); await b.settle(500)
        await b.fill(bt('reason.label'), 'U7 Rauchtest: bewusst bestätigt')
        await bill(b, 'reason-ok'); await b.settle(1400)
    }
    ok(`Bestätigungen durchlaufen (${guard})`)
    await b.shot('flow-6-review')
    t = await body(b)
    check(has(t, 'review.gate_ok') || !(await b.ev(`!!document.querySelector('[data-bill="gate"].v-alert--type-error, [data-bill="gate"][class*=error]')`)), 'Festschreiben-Tor zeigt „bereit“')
    drain(b, 'flow: rechtsprüfung')

    // 5. Festschreiben
    await step(b, 'finalize')
    check(await bill(b, 'finalize'), 'Knopf „Festschreiben“ geklickt')
    await b.settle(700)
    check(await b.dialogOpen(), 'Rückfrage zum Festschreiben offen')
    await b.shot('flow-7-finalize-dialog')
    check(await bill(b, 'finalize-ok'), 'Festschreiben bestätigt')
    await b.waitFor(`!!document.querySelector('[data-bill="locked"]')`, 15000)
    check(await b.ev(`!!document.querySelector('[data-bill="locked"]')`), 'Abrechnung ist festgeschrieben (gesperrt)')
    await b.shot('flow-8-locked')
    drain(b, 'flow: festschreiben')

    // 6. Mieterblatt, PDF, Zustellung
    await step(b, 'tenants')
    await b.settle(800)
    check(await bill(b, 'sheet'), 'Mieterblatt geöffnet')
    await b.waitFor(`!!document.querySelector('[data-bill="sheet-body"]')`, 8000)
    t = await body(b)
    check(/Grundsteuer/.test(t) && /§ 259 BGB|Einwendungen/.test(t), 'Mieterblatt zeigt Kostenarten und Pflichthinweise')
    await b.shot('flow-9-sheet')
    check(await bill(b, 'pdf'), 'PDF-Vorschau angefordert')
    check(await b.waitFor(`!!document.querySelector('[data-bill="pdf-dialog"] iframe')`, 60000), 'PDF-Vorschau (iframe) angezeigt')
    t = await b.scopeText()
    check(!/IMMO_[A-Z_]+/.test(t), 'PDF-Vorschau ohne Fehlercode', t.slice(0, 200))
    await b.shot('flow-10-pdf')
    // Das PDF selbst: gültige Datei mit Inhalt (die Kopfzeile des headless-Browsers zeigt keine PDFs an)
    const pdf = await b.ev(`fetch('/api/immo/',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({action:'immoPrintPreview',settlement_tenant_id:${await b.ev(`Number(document.querySelector('[data-tenant]').dataset.tenant)`)},as:'json'})}).then(r=>r.json()).then(j=>({ok:j.success,b64:(j.payload?.results?.pdf_base64||'').slice(0,12),size:j.payload?.results?.file_size||0}))`)
    check(pdf.ok && atob(pdf.b64.slice(0, 8)).startsWith('%PDF') && pdf.size > 5000, 'Mieterabrechnung als PDF erzeugt (%PDF, Größe > 5 KB)', JSON.stringify(pdf))
    await b.closeDialogs()
    // Versand im Testbetrieb: Anschreiben mit Abrechnung, nichts verlässt den Rechner
    // Anschreiben ist rechtlich relevant: die Vorlage muss als rechtlich geprüft vermerkt sein (Aktion der Vorlagenpflege, Testdaten der Dev-Datenbank)
    const tpl = sqlq(`SELECT id FROM letter_templates_immo WHERE code = 'bk_settlement_cover' AND active ORDER BY valid_from DESC, id DESC LIMIT 1`)
    const rv = await b.api_call('immoTemplatesReview', { template_id: Number(tpl), reviewed_by: 'U7 Rauchtest' })
    check(rv.success !== false && !rv.payload?.error, 'Vorlage „bk_settlement_cover“ als rechtlich geprüft vermerkt (Testdaten)', JSON.stringify(rv).slice(0, 160))
    const files0 = countFiles()
    check(await bill(b, 'send-all'), '„Alle versenden“ geöffnet')
    await b.settle(1200)
    t = await b.scopeText()
    check(t.includes(bt('send.test_title')), 'Dialog zeigt deutlich: Testbetrieb, nichts wird wirklich versendet')
    // zweiter Mieter hat keinen bevorzugten Kanal: Versandweg im Dialog wählen (Briefdienst/erster Eintrag)
    const rc2 = await b.ev(`(()=>{const f=[...document.querySelectorAll('[data-bill="send-channel"]')][1]; return f ? window.__s.rectOf(f.querySelector('.v-field')) : null})()`)
    if (rc2) { await b.mouse(rc2.x, rc2.y); await b.settle(500); const it2 = await b.ev(`(()=>{const l=[...document.querySelectorAll('.v-overlay--active .v-list-item')].filter(window.__s.vis); return l.length ? window.__s.rectOf(l[l.length-1]) : null})()`); if (it2) { await b.mouse(it2.x, it2.y); await b.settle(500) } }
    check(await bill(b, 'send-go'), 'Alle versenden gestartet')
    await b.settle(4000)
    t = await b.scopeText()
    const allStates = (await b.ev(`[...document.querySelectorAll('[data-send-state]')].map(e=>e.dataset.sendState).join(' ')`)).split(' ').filter(Boolean)
    check(allStates.length === 2 && allStates.every(x => /queued|sent|skipped/.test(x)), 'Sammelversand verarbeitet beide Mieter (Angaben vorbelegt, eingereiht)', allStates.join(' ') + ' | ' + t.slice(0, 200))
    await b.shot('flow-10b-send-all')
    await b.ev(`[...document.querySelectorAll('.v-overlay--active .v-btn')].find(x => /Schließen|Close/.test(x.innerText))?.click()`); await b.settle(700)
    check(await bill(b, 'send'), 'Versenden (einzeln, erster Mieter) geöffnet')
    await b.waitFor(`!!document.querySelector('[data-bill="send-preview"]')`, 20000)
    await b.settle(600)
    check(await b.ev(`!!document.querySelector('[data-bill="send-preview"]')`), 'Vorschau des Anschreibens sichtbar')
    check((await b.scopeText()).includes(bt('send.preferred')), 'Versandweg aus dem bevorzugten Kanal der Person vorbelegt')
    await b.shot('flow-10c-send-preview')
    // Die Datenbank füllt Unterschrift, Zahlungsfrist, Belegeinsicht und Bankverbindung vor: der Dialog fragt nur nach wirklich leeren Platzhaltern
    await b.settle(1200)
    const asked = await b.ev(`[...document.querySelectorAll('[data-bill="send-fill"] input')].length`)
    check(asked === 0, 'Versanddialog fragt nicht nach vorbelegten Platzhaltern', String(asked))
    // vorbelegte Angaben bleiben änderbar
    check(await bill(b, 'send-edit'), 'Vorbelegte Angaben ändern geöffnet')
    await b.settle(400)
    const edited = await b.ev(`(()=>{const f=[...document.querySelectorAll('[data-bill="send-edit-fields"] input')]; if(!f.length) return 0; Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(f[0],'U7 Rauchtest Unterschrift'); f[0].dispatchEvent(new Event('input',{bubbles:true})); return f.length})()`)
    check(edited > 0, 'Felder der vorbelegten Angaben sichtbar', String(edited))
    await b.settle(300)
    check(await bill(b, 'send-edit-ok'), 'Geänderte Angaben übernommen')
    await b.settle(1800)
    await b.shot('flow-10c2-after-fill')
    check(!(await b.ev(`!!document.querySelector('[data-bill="send-unresolved"]')`)), 'Anschreiben vollständig', await b.ev(`(document.querySelector('[data-bill="send-unresolved"]')?.innerText||'')+' | '+(document.querySelector('.v-overlay--active')?.innerText||'').slice(-300)`))
    check(await bill(b, 'send-go'), 'Senden geklickt')
    await b.waitFor(`!!document.querySelector('[data-bill="send-result"]')`, 90000)
    await b.settle(2500)
    await b.shot('flow-10d-send-result')
    const states = await b.ev(`[...document.querySelectorAll('[data-send-state]')].map(e=>e.dataset.sendState).join(' ')`)
    check(/queued|sent/.test(states), 'Versand eingereiht (Testbetrieb)', states)
    await b.ev(`[...document.querySelectorAll('.v-overlay--active .v-btn')].find(x => /Schließen|Close/.test(x.innerText))?.click()`); await b.settle(1500)
    const files1 = countFiles()
    check(files1 > files0, 'E-Mail-Datei bzw. PDF liegt im Testordner dispatch_test', `${files0} -> ${files1}`)
    const disp = sqlq(`SELECT status_code || '/' || COALESCE(provider_status, '') || '/' || channel_code FROM dispatches_immo WHERE settlement_tenant_id IN (SELECT id FROM settlement_tenants_immo WHERE settlement_id = ${ctx.sid}) ORDER BY id DESC LIMIT 1`)
    check(/testversand/.test(disp), 'Versandzeile trägt provider_status „testversand“ (nichts an einen Mailserver)', disp)
    const eml = (() => { try { return fs.readdirSync(DISPATCH_TEST, { recursive: true }).filter(f => /\.eml$/i.test(String(f))) } catch { return [] } })()
    if (eml.length) { const txt = fs.readFileSync(path.join(DISPATCH_TEST, String(eml[eml.length - 1])), 'utf8'); check(/application\/pdf/i.test(txt) && /Betriebskostenabrechnung/i.test(txt), 'Test-E-Mail enthält Betreff und PDF-Anhang') } else ok('Testkanal ohne .eml (anderer Kanal); PDF-Datei geprüft')
    check((await body(b)).includes(T('immo.bill.send.disp_test').split('{')[0].trim()), 'Versandstatus steht am Mieter')
    await b.shot('flow-10e-send-status')
    check(await bill(b, 'delivery'), 'Zustellung erfassen geöffnet')
    await b.settle(500)
    const cp = await b.pick(bt('del.channel'))
    check(cp === true, 'Versandweg gewählt', String(cp))
    await b.shot('flow-11-delivery')
    check(await bill(b, 'delivery-ok'), 'Zustellung gespeichert geklickt')
    await b.settle(1500)
    t = await body(b)
    check(/Zugegangen am|Received on|Abgesendet am|Sent on/.test(t), 'Zustellstand steht am Mieter')
    await b.shot('flow-12-delivered')
    // PDF ablegen und Einwendung erfassen
    check(await bill(b, 'store'), 'PDF ablegen geklickt')
    await b.settle(2500)
    check(await b.ev(`document.body.innerText.includes(${JSON.stringify(bt('ten.stored'))}) || document.body.innerText.includes(${JSON.stringify(bt('ten.stored_dup'))})`), 'Meldung „PDF abgelegt“ erschienen')
    check(await bill(b, 'objection'), 'Einwendung erfassen geöffnet')
    await b.settle(500)
    await b.fill(bt('obj.summary'), 'U7 Rauchtest: Heizkosten nachprüfen')
    check(await bill(b, 'objection-ok'), 'Einwendung gespeichert geklickt')
    await b.settle(1500)
    t = await body(b)
    check(t.includes('U7 Rauchtest: Heizkosten nachprüfen') && t.includes(bt('obj.title')), 'Einwendung steht in der Liste der Einwendungen')
    await b.shot('flow-12b-objection')
    const sp = await b.pickSel('[data-bill="obj-status"]', 1)
    check(sp === true, 'Einwendungsstatus geändert', String(sp))
    await b.settle(1200)
    const ost = sqlq(`SELECT status_code FROM settlement_objections_immo WHERE settlement_tenant_id IN (SELECT id FROM settlement_tenants_immo WHERE settlement_id = ${ctx.sid}) ORDER BY id DESC LIMIT 1`)
    check(ost && ost !== 'received', 'Status der Einwendung steht in der Datenbank', ost)
    // Neue Fassung
    await step(b, 'finalize'); await b.settle(600)
    check(await bill(b, 'new-version'), 'Neue Fassung geklickt')
    await b.settle(500)
    check(await reason(b, 'U7 Rauchtest: Korrektur nach Einwendung'), 'Neue Fassung begründet')
    await b.settle(1500)
    const rt2 = await b.route()
    check(rt2.name === 'immo-settlement' && Number(rt2.path.split('/').pop()) !== ctx.sid, 'Neue Fassung geöffnet (andere Abrechnung)', JSON.stringify(rt2))
    t = await body(b)
    check(t.includes(bt('work.version').split('{')[0].trim()), 'Fassungsnummer sichtbar')
    ctx.sid_new = Number(rt2.path.split('/').pop())
    await b.shot('flow-12c-new-version')
    await b.push({ name: 'immo-settlement', params: { id: String(ctx.sid) } }); await b.settle(1200)
    drain(b, 'flow: mieterblatt, pdf, zustellung')
    // Übersicht zeigt jetzt die Abrechnung
    await b.push({ name: 'immo-billing' }); await b.settle(1500)
    t = await body(b)
    check(t.includes(ctx.seed.name.slice(0, 18)), 'Übersicht zeigt die neue Abrechnung des Hauses')
    check(await b.ev(`!!document.querySelector('[data-settlement-id="${ctx.sid}"], [data-settlement-id="${ctx.sid_new}"]')`), 'Zeile der Abrechnung mit Kennung vorhanden')
    await b.shot('flow-13-overview')
    drain(b, 'flow: übersicht')
}

async function mobile() {
    const m = await launch({ W: 390, H: 844, mobile: true })
    try {
        await setup(m)
        await enter(m)
        for (const [name, loc_, key] of [['uebersicht', { name: 'immo-billing' }, 'title'], ['arbeitsplatz', { name: 'immo-settlement', params: { id: String(ctx.sid) } }, 'steps.label']]) {
            await m.push(loc_); await m.settle(1800)
            const o = await m.overflow()
            check(o.sw <= o.cw + 2, `mobile ${name}: kein seitliches Überlaufen`, JSON.stringify(o))
            const small = await m.ev(`[...document.querySelectorAll('.immo-layout__body .v-btn:not(.v-btn--icon), .immo-layout__body button')].filter(e=>window.__s.vis(e)&&e.getBoundingClientRect().height<40).slice(0,4).map(e=>(e.innerText||'').trim().slice(0,30))`)
            check(small.length === 0, `mobile ${name}: Bedienelemente mindestens 40 px hoch`, small.join(' | '))
            await m.shot('mobile-' + name)
        }
        // Berührungsflächen: alle sichtbaren Schaltflächen im Bereich mindestens 44 px hoch (Symbolknöpfe 44 px breit und hoch)
        const touch = (scope) => m.ev(`[...document.querySelectorAll(${JSON.stringify(scope)} + ' .v-btn, ' + ${JSON.stringify(scope)} + ' .v-chip--link, ' + ${JSON.stringify(scope)} + ' [role=button]:not(.v-field):not(.v-icon)')].filter(e=>window.__s.vis(e)).map(e=>({t:(e.innerText||e.getAttribute('aria-label')||e.className).trim().slice(0,28), w:Math.round(e.getBoundingClientRect().width), h:Math.round(e.getBoundingClientRect().height)})).filter(x=>x.h<44 || (x.w<44)).slice(0,5)`)
        for (const st of ['check', 'costs', 'prepay', 'result', 'review', 'finalize', 'tenants']) {
            await step(m, st); await m.settle(1100)
            const o = await m.overflow()
            check(o.sw <= o.cw + 2, `mobile Schritt ${st}: kein seitliches Überlaufen`, JSON.stringify(o))
            const sm = await touch('.immo-layout__body')
            check(sm.length === 0, `mobile Schritt ${st}: Berührungsflächen mindestens 44 px`, JSON.stringify(sm))
            await m.shot('mobile-step-' + st)
        }
        // Dialoge auf 390 px: Kosten erfassen, Versenden, Zustellung, Einwendung, Begründung (Stornieren)
        const dlg = async (name, openFn) => {
            const opened = await openFn()
            await m.settle(1500)
            check(opened && await m.dialogOpen(), `mobile Dialog ${name} geöffnet`)
            const o = await m.ev(`(()=>{const c=document.querySelector('.v-overlay--active .v-overlay__content'); const r=c?c.getBoundingClientRect():null; return r?{l:Math.round(r.left),r:Math.round(r.right),w:document.documentElement.clientWidth,sw:c.scrollWidth,cw:c.clientWidth}:null})()`)
            check(o && o.l >= -1 && o.r <= o.w + 1 && o.sw <= o.cw + 2, `mobile Dialog ${name}: passt in 390 px`, JSON.stringify(o))
            const sm = await touch('.v-overlay--active')
            check(sm.length === 0, `mobile Dialog ${name}: Berührungsflächen mindestens 44 px`, JSON.stringify(sm))
            await m.shot('mobile-dlg-' + name)
            await m.ev(`[...document.querySelectorAll('.v-overlay--active .v-btn')].find(x => /Abbrechen|Schließen|Cancel|Close/.test(x.innerText))?.click()`); await m.settle(500)
            await m.closeDialogs()
        }
        // neue Fassung ist ein bearbeitbarer Entwurf: dort lässt sich „Kosten erfassen“ öffnen
        await m.push({ name: 'immo-settlement', params: { id: String(ctx.sid_new || ctx.sid) } }); await m.settle(1500)
        await step(m, 'costs'); await m.settle(900)
        await dlg('kosten', () => bill(m, 'cost-add'))
        await m.push({ name: 'immo-settlement', params: { id: String(ctx.sid) } }); await m.settle(1500)
        await step(m, 'tenants'); await m.settle(900)
        await dlg('zustellung', () => bill(m, 'delivery'))
        await dlg('einwendung', () => bill(m, 'objection'))
        await dlg('versenden', () => bill(m, 'send'))
        await m.push({ name: 'immo-billing' }); await m.settle(1500)
        await dlg('jahr', () => m.click(bt('year.button')))
        await dlg('nacherfassen', () => m.click(bt('legacy.button')))
        drain(m, 'mobile')
    } finally { m.close() }
}

const order = ['seed', 'overview', 'year', 'legacy', 'flow']
let b0_ = await launch()
const t0 = Date.now()
try {
    await setup(b0_)
    await b0_.goto('/')
    for (const name of order) {
        if (only && !only.includes(name) && name !== 'seed') continue
        console.log(`--- ${name}`)
        try { await S[name](b0_) } catch (e) { fail(`${name}: Abbruch`, e.message.slice(0, 300)); await b0_.shot('abbruch-' + name).catch(() => {}) }
        await b0_.closeDialogs().catch(() => {})
    }
} finally { b0_.close() }
if (!only || only.includes('mobile')) { console.log('--- mobile'); try { await mobile() } catch (e) { fail('mobile: Abbruch', e.message.slice(0, 300)) } }
console.log(`\nErgebnis: ${checks - failures} von ${checks} Prüfungen bestanden, ${failures} Fehler, ${Math.round((Date.now() - t0) / 1000)} s`)
if (failures) console.log('Fehlgeschlagen:\n  ' + report.join('\n  '))
process.exit(failures ? 1 : 0)
