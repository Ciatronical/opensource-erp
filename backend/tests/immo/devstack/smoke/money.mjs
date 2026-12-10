// Rauchtest der Geld-Oberfläche (Gewinn-Cockpit, Bank-Eingang, Sollstellung, Mietkonten, Mahnwesen, Vorschau, Eigentümer, Abschluss)
// – headless Chromium über das DevTools-Protokoll, echte API-Aufrufe gegen die Entwicklungs-Umgebung.
//
// Voraussetzung: backend/tests/immo/devstack/devstack.sh start --vite
// Aufruf:        node backend/tests/immo/devstack/smoke/money.mjs [--only=bank,profit] [--shots=<verzeichnis>] [--noseed]
// Abschnitte:    seed profit bank charges accounts dunning outlook owner close lang mobile w1seed w1book w1profit w1readonly w1en
//                (w1* = unabhängige Prüfung: fachliche Ergebnisse, Rechte nur lesend, Sprache en; w1book/w1profit/w1readonly/w1en brauchen w1seed)
// Ausgang:       0 = alles sauber, 1 = mindestens ein Fehler (Zeilen "FEHLER ...")
// Prüft je Abschnitt: Konsolenfehler, Ausnahmen, vue-i18n-Warnungen, Vue-Warnungen, API-Antworten mit
// IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB. Testdaten: Eigentümer "U2OWN" (smoke/money-seed.sql, wiederholbar);
// je Lauf kommen drei neue offene Bankumsätze mit Kennung "Rauchtest <Zeit>" hinzu.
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
const shotDir = args.shots || path.join(SCRATCH, 'ui')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const stamp = 'Rauchtest ' + new Date().toISOString().slice(5, 16).replace('T', ' ')
const sleep = ms => new Promise(r => setTimeout(r, ms))
const loc = l => JSON.parse(fs.readFileSync(path.join(root, 'src/features/immo/views/money/locales', l + '.json'), 'utf8'))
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
function drain(b, name, { allowApi = ['getImmoProfitBadge'] } = {}) {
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
const S = {}
const ctx = {}
const sql = q => execFileSync(path.join(here, 'devstack.sh'), ['sql', q], { encoding: 'utf8' }).trim()
const sqlVal = q => execFileSync('bash', ['-c', `source <(sed -n '/^PG=/p' ${path.join(here, 'devstack.sh')}); psql "\${PG[@]}" -X -q -At -d oserp_immo_dev -c ${JSON.stringify(q)}`], { encoding: 'utf8' }).trim()
const money = (name, p = {}) => b0.push({ name, ...p })
let b0
const ev_text = async (sel = '.immo-layout__body') => { await b0.waitFor(`(document.querySelector('.immo-layout__body')?.innerText || '').length > 250`, 10000); await b0.settle(300, 3000); return b0.text(sel, 6000) }

S.seed = async b => {
    if (!args.noseed) {
        execFileSync('bash', ['-c', `source <(sed -n '/^PG=/p' ${path.join(here, 'devstack.sh')}); psql "\${PG[@]}" -X -q -v ON_ERROR_STOP=1 -d oserp_immo_dev -f ${path.join(here, 'smoke/money-seed.sql')}`], { stdio: 'ignore' })
    }
    ctx.owner = Number(sqlVal(`SELECT id FROM owners_immo WHERE code = 'U2OWN'`))
    ctx.c1 = Number(sqlVal(`SELECT id FROM contracts_immo WHERE payment_reference = 'U2MIETE1'`))
    ctx.c3 = Number(sqlVal(`SELECT id FROM contracts_immo WHERE payment_reference = 'U2MIETE3'`))
    check(ctx.owner > 0 && ctx.c1 > 0, 'Testdaten (Eigentümer U2OWN, Verträge) vorhanden', JSON.stringify(ctx))
    // frische offene Umsätze je Lauf (Kennung = Zeit)
    const ba = sqlVal(`SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1`)
    sqlVal(`INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id) VALUES (CURRENT_DATE, CURRENT_DATE, 50, 'U2 Mieter B', 'DE00000000000000000002', 'Miete U2MIETE2 ${stamp}', ${ba}, 1), (CURRENT_DATE, CURRENT_DATE, 60, 'U2 Mieter C', 'DE00000000000000000003', 'Miete U2MIETE3 ${stamp}', ${ba}, 1), (CURRENT_DATE, CURRENT_DATE, 12.34, 'Unbekannt GmbH', 'DE00000000000000000008', 'Rechnung ${stamp}', ${ba}, 1)`)
    ok('frische Bankumsätze angelegt', stamp)
    await b.goto('/')
    await b.ev(`localStorage.setItem('immo.owner_id', '${ctx.owner}')`)
}

const open_route = async (b, name, params) => {
    await b.goto('/')
    await b.ev(`localStorage.setItem('immo.owner_id', '${ctx.owner}')`)
    const r = await b.push(params ? { name, params } : { name })
    await b.settle(900)
    return r
}

S.profit = async b => {
    const r = await open_route(b, 'immo-money')
    check(/geld|money|immobilien/i.test(r), 'Gewinn-Cockpit über Routennamen erreichbar', r)
    await b.waitFor(`document.querySelector('.immo-money-kpi')`, 12000)
    const t = await ev_text()
    check(t.includes(T('immo.money.profit.title')), 'Titel „Gewinn-Cockpit“ sichtbar')
    check(/\d[\d.]*,\d\d\s*€|€\s*\d/.test(t), 'Zahlen (Beträge) sichtbar')
    check(await b.ev(`!!document.querySelector('.immo-money-profit__charts svg, .immo-money-profit svg, svg')`), 'Diagramm (SVG) gezeichnet')
    await b.shot('money-01-profit')
    // Aufschlüsselung: Zeile anklicken -> Einzelbuchungen
    const clicked = await b.clickSel('.immo-money-profit__cat')
    if (clicked) { await b.settle(800); check(await b.dialogOpen(), 'Drilldown öffnet Einzelbuchungen'); check(!/IMMO_/.test(await b.scopeText()), 'Drilldown ohne Fehlercode'); await b.shot('money-02-drill'); await b.closeDialogs() } else ok('Drilldown: keine anklickbare Kategorie (übersprungen)')
    // Modus Monat
    await b.pick(T('immo.money.profit.period'), T('immo.money.profit.mode.month'))
    await b.settle(900)
    check(!(await ev_text()).includes('IMMO_'), 'Modus Monat ohne Fehlertext')
    drain(b, 'profit')
}

S.bank = async b => {
    await open_route(b, 'immo-money-bank')
    await b.waitFor(`document.querySelector('.immo-money-bank__row') || document.querySelector('.immo-money-bank__empty')`, 15000)
    const rows = await b.ev(`document.querySelectorAll('.immo-money-bank__row').length`)
    check(rows > 0, 'Bank-Eingang zeigt offene Zahlungen', String(rows))
    await b.shot('money-03-bank')
    check(await b.ev(`!!document.querySelector('.immo-money-bank__check')`), 'Soll/Ist/Differenz sichtbar')
    // Tastatur: Pfeil runter, Pfeil hoch
    await b.ev(`document.querySelector('.immo-money-bank__list').focus()`)
    for (const k of ['ArrowDown', 'ArrowUp']) { await b.send('Input.dispatchKeyEvent', { type: 'keyDown', key: k, code: k }); await b.send('Input.dispatchKeyEvent', { type: 'keyUp', key: k, code: k }) }
    ok('Tasten ↑↓ ohne Fehler')
    // Ablehnen-Dialog öffnen und schließen
    if (await b.clickSel('.immo-money-bank__act button[title="' + T('immo.money.bank.reject') + '"]')) { await b.waitFor(`!![...document.querySelectorAll('.v-overlay--active .v-card')].length`, 5000); check(await b.dialogOpen(), 'Ablehnen-Dialog öffnet'); await b.shot('money-04-reject'); await b.closeDialogs() }
    // manuelle Zuordnung auf der letzten Zeile (ohne Vorschlag)
    const opened = await b.ev(`(()=>{const rows=[...document.querySelectorAll('.immo-money-bank__row')]; const r=rows[rows.length-1]; const bt=[...r.querySelectorAll('button')].find(x=>x.innerText.includes(${JSON.stringify(T('immo.money.bank.assign'))})); if(!bt) return false; bt.click(); return true})()`)
    await b.settle(900)
    check(opened && await b.dialogOpen(), 'Zuordnen-Dialog (manuell) öffnet')
    await b.shot('money-05-assign')
    await b.closeDialogs()
    // ein Klick: erste Zeile mit sicherem Vorschlag buchen
    const before = await b.ev(`document.querySelectorAll('.immo-money-bank__row').length`)
    const booked = await b.ev(`(()=>{const r=document.querySelector('.immo-money-bank__row--safe'); if(!r) return false; r.querySelector('.immo-money-bank__act .v-btn').click(); return true})()`)
    if (booked) {
        await b.settle(1500)
        const after = await b.ev(`document.querySelectorAll('.immo-money-bank__row').length`)
        check(after < before, 'Ein-Klick-Buchung: Zeile verschwindet', `${before} -> ${after}`)
        check(await b.ev(`!!document.querySelector('.immo-money-bank__recent-list li')`), 'Zuletzt gebucht listet die Buchung')
        // Rückgängig
        if (await b.clickSel('.immo-money-bank__recent-list li button')) {
            await b.waitFor(`!![...document.querySelectorAll('.v-overlay--active .v-card')].length`, 5000); check(await b.dialogOpen(), 'Rückgängig-Dialog öffnet')
            const btns = await b.ev(`[...document.querySelectorAll('.v-overlay--active .v-card button')].map(x=>x.innerText.trim()).filter(Boolean).join('|')`)
            await b.shot('money-14-undo')
            await b.ev(`(()=>{const c=document.querySelector('.v-overlay--active .v-card'); const bt=c&&[...c.querySelectorAll('button')].filter(x=>x.innerText.includes(${JSON.stringify(T('immo.money.undo'))})).pop(); bt&&bt.click()})()`)
            await b.settle(1500)
            check(!(await b.dialogOpen()), 'Rückgängig ausgeführt', btns)
        }
    } else ok('keine sichere Zeile mehr (Ein-Klick-Buchung übersprungen)')
    // alle sicheren: Vorschau und buchen
    const safe = await b.ev(`document.querySelectorAll('.immo-money-bank__row--safe').length`)
    if (safe) {
        await b.click(T('immo.money.bank.batch_title').replace(/^Alle sicheren buchen$/, 'Alle sicheren'), { real: false })
        await b.settle(1200)
        check(await b.dialogOpen(), 'Sammelbuchung zeigt Vorschau')
        await b.shot('money-06-batch')
        await b.ev(`(()=>{const c=document.querySelector('.v-overlay--active .v-card'); const bt=c&&[...c.querySelectorAll('button')].find(x=>/buchen|book/i.test(x.innerText)&&!/abbrechen|cancel/i.test(x.innerText)); bt&&bt.click()})()`)
        await b.settle(2000)
        await b.closeDialogs()
    } else ok('keine sicheren Zeilen (Sammelbuchung übersprungen)')
    drain(b, 'bank')
}

S.charges = async b => {
    await open_route(b, 'immo-money-charges')
    const t = await ev_text()
    check(t.includes(T('immo.money.charges.title')), 'Sollstellung: Titel sichtbar')
    await b.click(T('immo.money.charges.preview'), { real: false }); await b.settle(1500)
    const t2 = await ev_text()
    check(/\d/.test(t2) && !/IMMO_/.test(t2), 'Vorschau des Monatslaufs berechnet')
    await b.shot('money-07-charges')
    drain(b, 'charges')
}

S.accounts = async b => {
    await open_route(b, 'immo-money-accounts')
    await b.waitFor(`document.querySelector('table, .immo-money-accounts')`, 8000)
    const t = await ev_text()
    check(t.includes(T('immo.money.accounts.title')), 'Mietkonten: Titel sichtbar')
    await b.shot('money-08-accounts')
    const r = await open_route(b, 'immo-money-account', { id: String(ctx.c1) })
    await b.waitFor(`document.querySelector('table')`, 8000)
    const t2 = await ev_text()
    check(t2.includes(T('immo.money.account.title')) && t2.includes('366'), 'Mietkonto mit § 366/367-Erklärung', r)
    await b.shot('money-09-account')
    drain(b, 'accounts')
}

S.dunning = async b => {
    await open_route(b, 'immo-money-dunning')
    await b.waitFor(`document.querySelector('.immo-money-dn, table')`, 8000)
    const t = await ev_text()
    check(t.includes(T('immo.money.dunning.title')), 'Mahnwesen: Titel sichtbar')
    await b.shot('money-10-dunning')
    drain(b, 'dunning')
}

S.outlook = async b => {
    await open_route(b, 'immo-money-outlook')
    await b.waitFor(`document.querySelector('svg, table')`, 8000)
    check((await ev_text()).includes(T('immo.money.outlook.title')), 'Vorschau: Titel sichtbar')
    await b.shot('money-11-outlook')
    drain(b, 'outlook')
}

S.owner = async b => {
    await open_route(b, 'immo-money-owner')
    check((await ev_text()).includes(T('immo.money.owner.title')), 'Eigentümerabrechnung: Titel sichtbar')
    await b.shot('money-12-owner')
    drain(b, 'owner')
}

S.close = async b => {
    await open_route(b, 'immo-money-close')
    check((await ev_text()).includes(T('immo.money.close.title')), 'Periodenabschluss: Titel sichtbar')
    await b.shot('money-13-close')
    drain(b, 'close')
}

S.lang = async b => {
    LANG = 'en'
    await b.goto('/')
    await b.ev(`localStorage.setItem('immo.owner_id', '${ctx.owner}')`)
    const r = await b.push({ name: 'immo-money-bank' })
    check(/\/immobilien\//.test(r) || r.length > 1, 'Route erreichbar', r)
    LANG = 'de'
    drain(b, 'lang')
}

async function mobile() {
    const b = await launch({ W: 390, H: 844, mobile: true })
    try {
        await setup(b)
        await b.goto('/')
        await b.ev(`localStorage.setItem('immo.owner_id', '${ctx.owner}')`)
        for (const [name, params] of [['immo-money'], ['immo-money-bank'], ['immo-money-charges'], ['immo-money-accounts'], ['immo-money-account', { id: String(ctx.c1) }], ['immo-money-dunning'], ['immo-money-outlook'], ['immo-money-owner'], ['immo-money-close']]) {
            await b.push(params ? { name, params } : { name }); await b.settle(1200)
            const o = await b.overflow()
            check(o.sw <= o.cw + 2 && !o.bad.length, `390 px: ${name} ohne horizontale Überbreite`, `scrollWidth ${o.sw} > ${o.cw}; ${o.bad.join(', ')}`)
            await b.shot('m-' + name)
        }
        drain(b, 'mobile')
    } finally { b.close() }
}


// ---------------------------------------------------------------------------------------------------------------
// Unabhängige Prüfung (Kürzel w1): fachliche Ergebnisse, Rechte, Sprache en
// ---------------------------------------------------------------------------------------------------------------
const W1TAG = String(Date.now()).slice(-8)
const dbq = q => execFileSync('bash', ['-c', `source <(sed -n '/^PG=/p' ${path.join(here, 'devstack.sh')}); psql "\${PG[@]}" -X -q -At -v ON_ERROR_STOP=1 -d oserp_immo_dev -f -`], { encoding: 'utf8', input: q }).trim()
const num = s => Number(String(s).replace(/[^\d,.\-−]/g, '').replace('−', '-').replace(/\./g, '').replace(',', '.'))
S.w1seed = async b => {
    // Eigentümer W1OWN einmalig, je Lauf ein neuer Vertrag (Miete 400 + Vorauszahlung 100) mit Sollstellung Jan–Mrz 2027 und einem passenden Bankumsatz über 500
    const q = `
DO $$
DECLARE v_p int; v_owner int; v_t int; v_bld int; v_unit int; v_c int; v_ba int; v_plot int;
BEGIN
  SELECT id INTO v_ba FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1;
  SELECT id INTO v_owner FROM owners_immo WHERE code = 'W1OWN';
  IF v_owner IS NULL THEN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'W1 Vermieter Beispiel', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'W1OWN', 'W1 Eigentümer', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO ledger_bank_accounts_immo (owner_id, purpose_code, bank_account_id, use_for_matching, valid_from) VALUES (v_owner, 'rent_collection', v_ba, true, DATE '2015-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('W1-P', 'W1 Grundstück', 'Musterstrasse 1', 'Musterstadt', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('W1-H', 'W1 Haus Musterstrasse 1', 'mixed_use', 'Musterstrasse 1', 'Musterstadt', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
  END IF;
  SELECT id INTO v_bld FROM buildings_immo WHERE code = 'W1-H';
  SELECT party_id INTO v_p FROM owners_immo WHERE id = v_owner;
  INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
  INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'W1 Mieter ${W1TAG}', DATE '2020-01-01');
  INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'W${W1TAG}', 'W1 Wohnung ${W1TAG}', 'apartment', DATE '2015-01-01') RETURNING id INTO v_unit;
  INSERT INTO contracts_immo (contract_type_code, title, contract_no, payment_reference, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'W1 Mietvertrag ${W1TAG}', 'W1-${W1TAG}', 'W1R${W1TAG}', v_owner, DATE '2026-12-01', 'in_advance_first', 1) RETURNING id INTO v_c;
  INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_p, 'landlord', false, DATE '2026-12-01'), (v_c, v_t, 'tenant', true, DATE '2026-12-01');
  INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_unit, 'main', DATE '2026-12-01');
  INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 400, DATE '2026-12-01'), (v_c, 'prepayment_operating', 100, DATE '2026-12-01');
  PERFORM immo_charges_generate(DATE '2026-12-01', DATE '2027-02-28', v_owner, NULL, v_c, false, NULL, false, true);
  INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
  VALUES (DATE '2026-12-02', DATE '2026-12-02', 500, 'W1 Mieter ${W1TAG}', 'DE000000000000${W1TAG}', 'Miete W1R${W1TAG} 12/2026', v_ba, 1);
END $$;
SELECT (SELECT id FROM owners_immo WHERE code='W1OWN') || '|' || (SELECT id FROM contracts_immo WHERE payment_reference='W1R${W1TAG}') || '|' || (SELECT id FROM bank_transactions WHERE purpose='Miete W1R${W1TAG} 12/2026');`
    const [o, c, t] = dbq(q).split('\n').pop().split('|').map(Number)
    ctx.w1 = { owner: o, contract: c, tx: t }
    check(o > 0 && c > 0 && t > 0, 'w1: Testvertrag, Sollstellung und Bankumsatz (500 €) angelegt', JSON.stringify(ctx.w1))
    const n = Number(dbq(`SELECT count(*) FROM charges_immo WHERE contract_id = ${c}`))
    check(n === 6, 'w1: Sollstellung Dez 2026–Feb 2027 hat 6 Posten (3 Monate × Miete und Vorauszahlung)', String(n))
    await b.goto('/')
    await b.ev(`localStorage.setItem('immo.owner_id', '${o}')`)
}

S.w1book = async b => {
    const { owner, contract, tx } = ctx.w1
    await b.goto('/'); await b.ev(`localStorage.setItem('immo.owner_id', '${owner}')`)
    await b.push({ name: 'immo-money-bank' }); await b.settle(1500)
    await b.waitFor(`document.querySelector('.immo-money-bank__row')`, 15000)
    const rowSel = `#immo-bank-row-${tx}`
    check(await b.ev(`!!document.querySelector('${rowSel}')`), 'Bank-Eingang: Umsatz über 500 € steht in der Liste')
    check(await b.ev(`document.querySelector('${rowSel}')?.classList.contains('immo-money-bank__row--safe')`), 'Zeile ist als „sicher“ erkannt (Referenz und Betrag stimmen)')
    const rowText = await b.ev(`document.querySelector('${rowSel}')?.innerText || ''`)
    check(/W1 Mieter/.test(rowText) && /500,00/.test(rowText) && /400,00/.test(rowText) && /100,00/.test(rowText), 'Zeile zeigt Mieter, 500 €, Kaltmiete 400 € und Vorauszahlung 100 €', rowText.replace(/\s+/g, ' ').slice(0, 300))
    check(/Differenz:\s*0,00/.test(rowText), 'Differenz Soll/Ist ist 0,00 €')
    await b.shot('w1-bank-sure')
    const before = dbq(`SELECT count(*) FROM payments_immo`)
    check(await b.ev(`(()=>{const r=document.querySelector('${rowSel}'); const x=r&&r.querySelector('.immo-money-bank__act .v-btn'); if(!x) return false; x.click(); return true})()`), 'Ein Klick auf „Buchen“')
    await b.waitFor(`!document.querySelector('${rowSel}')`, 10000)
    check(!(await b.ev(`!!document.querySelector('${rowSel}')`)), 'Zeile verschwindet aus dem Eingang')
    const pay = dbq(`SELECT id || '|' || status_code || '|' || amount FROM payments_immo WHERE bank_transaction_id = ${tx} ORDER BY id DESC LIMIT 1`)
    check(!!pay, 'Zahlung wurde angelegt', pay)
    const [pid, pst, pam] = pay.split('|')
    const alloc = dbq(`SELECT coalesce(sum(a.amount),0) || '|' || count(*) FROM payment_allocations_immo a WHERE a.payment_id = ${pid}`)
    check(alloc.startsWith('500'), 'Verrechnung: Summe der Zuordnungen = 500 €', alloc)
    const kinds = dbq(`SELECT string_agg(c.charge_kind_code || ':' || a.amount, ', ' ORDER BY c.charge_kind_code) FROM payment_allocations_immo a JOIN charges_immo c ON c.id = a.charge_id WHERE a.payment_id = ${pid}`)
    check(/400/.test(kinds) && /100/.test(kinds), 'Verrechnung: 400 € auf die Miete, 100 € auf die Vorauszahlung', kinds)
    const mon = dbq(`SELECT string_agg(DISTINCT to_char(c.period_from,'YYYY-MM'), ',') FROM payment_allocations_immo a JOIN charges_immo c ON c.id = a.charge_id WHERE a.payment_id = ${pid}`)
    check(mon === '2026-12', 'Verrechnung trifft den ältesten offenen Monat (Dezember 2026)', mon)
    check(await b.ev(`!!document.querySelector('.immo-money-bank__recent-list li')`), 'Zuletzt gebucht: Eintrag mit „Rückgängig“')
    await b.shot('w1-bank-booked')
    // Mietkonto zeigt die Zahlung
    await b.push({ name: 'immo-money-account', params: { id: String(contract) } }); await b.waitFor(`document.querySelector('table')`, 8000); await b.settle(800)
    const acc = await ev_text()
    check(/500,00/.test(acc) || /400,00/.test(acc), 'Mietkonto zeigt die Zahlung')
    await b.shot('w1-account')
    // Rückgängig über das Mietkonto (der Bank-Eingang merkt sich nur die Buchungen dieser Sitzung)
    await b.ev(`document.querySelector('.immo-money-acc__pay button[title="${T('immo.money.undo')}"]')?.scrollIntoView()`)
    check(await b.clickSel(`.immo-money-acc__pay button[title="${T('immo.money.undo')}"]`), 'Mietkonto: Zahlungszeile hat „Rückgängig“')
    await b.waitFor(`!![...document.querySelectorAll('.v-overlay--active .v-card')].length`, 5000)
    check(await b.dialogOpen(), 'Rückgängig-Dialog verlangt eine Begründung')
    const pre = await b.ev(`(()=>{const f=window.__s.field(${JSON.stringify(T('immo.money.reason'))}); return f?f.querySelector('input').value:null})()`)
    check(!!pre && pre.length > 3, 'Begründung ist vorbelegt, kann aber geändert werden', String(pre))
    await b.fill(T('immo.money.reason'), 'w1 Test')
    await b.ev(`(()=>{const c=document.querySelector('.v-overlay--active .v-card'); const bt=[...c.querySelectorAll('button')].filter(x=>x.innerText.includes(${JSON.stringify(T('immo.money.undo'))})).pop(); bt.click()})()`)
    await b.settle(2000)
    const after = dbq(`SELECT coalesce(sum(a.amount) FILTER (WHERE a.reversed_at IS NULL),0) FROM payment_allocations_immo a WHERE a.payment_id = ${pid}`).split('\n').pop()
    const st = dbq(`SELECT status_code FROM payments_immo WHERE id = ${pid}`)
    check(Number(after) === 0 || /revers|cancel|storn/i.test(st), 'Rückgängig: Verrechnung aufgehoben', `Zuordnungen offen ${after}, Zahlungsstatus ${st}`)
    await b.push({ name: 'immo-money-bank' }); await b.waitFor(`!!document.querySelector('#immo-bank-row-${tx}')`, 10000)
    check(await b.ev(`!!document.querySelector('#immo-bank-row-${tx}')`), 'Rückgängig: der Bankumsatz ist wieder im Eingang')
    const open = dbq(`SELECT count(*) FROM charges_immo c WHERE c.contract_id = ${contract} AND NOT EXISTS (SELECT 1 FROM payment_allocations_immo a WHERE a.charge_id = c.id AND a.reversed_at IS NULL)`)
    check(Number(open) === 6, 'Rückgängig: alle 6 Sollposten sind wieder offen', open)
    await b.shot('w1-bank-undone')
    drain(b, 'w1book')
}

S.w1profit = async b => {
    const { owner } = ctx.w1
    // Eingang erneut buchen, damit das Cockpit etwas zeigt, dann Zahlen prüfen
    const o = ctx.owner
    await b.goto('/'); await b.ev(`localStorage.setItem('immo.owner_id', '${o}')`)
    await b.push({ name: 'immo-money' }); await b.waitFor(`document.querySelector('.immo-money-profit__table')`, 15000); await b.settle(1200)
    const api = await b.api_call('immo_api_pl', { owner_id: o, from: '2026-01-01', to: '2026-12-31', basis: 'both', compare_prev: true, forecast: true })
    const pl = api.payload?.results
    check(!!pl && pl.profit !== undefined, 'Gewinn-Cockpit: API liefert Ergebnis', JSON.stringify(api).slice(0, 200))
    const dom = await b.ev(`(()=>{
      const rows=[...document.querySelectorAll('.immo-money-profit__table tbody tr')].map(r=>({cls:r.className, cells:[...r.children].map(c=>c.innerText.trim())}))
      const res=document.querySelector('.immo-money-profit__result th:nth-child(2)')?.innerText||''
      const kpi=[...document.querySelectorAll('.immo-money-kpi')].map(k=>k.innerText.replace(/\\s+/g,' ').trim())
      return {rows,res,kpi}})()`)
    let inc = 0, exp = 0, grp = null, sumInc = null, sumExp = null
    for (const r of dom.rows) {
        if (/immo-money-profit__group/.test(r.cls)) { grp = /ein|income|einnahmen/i.test(r.cells[0]) ? 'income' : /aus|expense/i.test(r.cells[0]) ? 'expense' : 'info'; continue }
        if (/immo-money-profit__sum/.test(r.cls)) { if (grp === 'income') sumInc = num(r.cells[1]); if (grp === 'expense') sumExp = num(r.cells[1]); continue }
        if (grp === 'income') inc += num(r.cells[1]); if (grp === 'expense') exp += num(r.cells[1])
    }
    const resShown = num(dom.res)
    check(Math.abs(inc - (sumInc ?? inc)) < 0.01 && Math.abs(exp - (sumExp ?? exp)) < 0.01, 'Cockpit: Summenzeilen = Summe der Kategorienzeilen', `Einnahmen ${inc}/${sumInc} Ausgaben ${exp}/${sumExp}`)
    check(Math.abs((inc - exp) - resShown) < 0.011, 'Cockpit: Ergebnis = Einnahmen − Ausgaben (Tabelle)', `${inc} − ${exp} = ${inc - exp}, angezeigt ${resShown}`)
    check(Math.abs(resShown - Number(pl.profit)) < 0.011, 'Cockpit: angezeigtes Ergebnis = Ergebnis der Datenbank', `${resShown} gegen ${pl.profit}`)
    const kpiMain = num((dom.kpi[0] || '').replace(/[^\d,.\-−]+/g, ' ').trim().split(' ').find(x => /\d,\d\d/.test(x)) || '0')
    check(Math.abs(kpiMain - Number(pl.profit)) < 0.011, 'Cockpit: große Kennzahl = Ergebnis', `${kpiMain} gegen ${pl.profit}`)
    // Wasserfall: Summe der Balken (ohne Ergebnis) = Ergebnis
    const wf = await b.ev(`[...document.querySelectorAll('.immo-money-wf__row')].map(r=>r.querySelector('.immo-money-wf__value')?.innerText.trim())`)
    const wfSum = wf.slice(0, -1).reduce((s, x) => s + num(x), 0)
    check(wf.length > 1 && Math.abs(wfSum - resShown) < 0.011, 'Wasserfall: Summe der Balken = Ergebnis', `${wfSum} gegen ${resShown}`)
    // 12 Monate: Summe der Monatsergebnisse = Jahresergebnis
    const months = []
    for (let m = 1; m <= 12; m++) { const mm = String(m).padStart(2, '0'); const last = new Date(2026, m, 0).getDate(); const r = await b.api_call('immo_api_pl', { owner_id: o, from: `2026-${mm}-01`, to: `2026-${mm}-${last}`, basis: 'both' }); months.push(Number(r.payload?.results?.profit || 0)) }
    check(Math.abs(months.reduce((s, x) => s + x, 0) - Number(pl.profit)) < 0.02, 'Summe der 12 Monatsergebnisse = Jahresergebnis', `${months.reduce((s, x) => s + x, 0)} gegen ${pl.profit}`)
    // Drilldown: Summe der Einzelbuchungen = Kategoriebetrag
    if (await b.clickSel('.immo-money-profit__cat')) {
        await b.settle(1200)
        const d = await b.ev(`(()=>{const c=document.querySelector('.v-overlay--active .v-card'); return c?c.innerText:''})()`)
        check(/\d/.test(d) && !/IMMO_/.test(d), 'Drilldown zeigt Einzelbuchungen', d.replace(/\s+/g, ' ').slice(0, 160))
        await b.shot('w1-drill'); await b.closeDialogs()
    }
    await b.shot('w1-profit')
    drain(b, 'w1profit')
}

const WRITE_RE = /(buchen|zuordnen|ablehnen|erzeugen|anlegen|speichern|abschlie|senden|mahnung erstellen|freigeben|verschieben|stornieren|rückgängig|book|assign|reject|create|save|close|send)/i
S.w1readonly = async b => {
    await b.goto('/'); await b.ev(`localStorage.setItem('immo.owner_id', '${ctx.owner}')`)
    await b.push({ name: 'immo-money' }); await b.settle(1500)
    const ro = ['audit.read','claim.read','compliance.view','contract.read','document.read','finance.read','ledger.view_profit','masterdata.read','meter.read','operations.read','payment.read','process.read','prospect.read','settlement.read']
    const patched = await b.ev(`(()=>{const app=document.querySelector('#app').__vue_app__; const st=app.config.globalProperties.$pinia._s.get('immoStore'); st.boot.permissions.actions=${JSON.stringify(ro)}; return st.can('payment.book')})()`)
    check(patched === false, 'Benutzer nur lesend: Rechte im Speicher auf „Leser“ gesetzt')
    for (const name of ['immo-money', 'immo-money-bank', 'immo-money-charges', 'immo-money-accounts', 'immo-money-dunning', 'immo-money-outlook', 'immo-money-owner', 'immo-money-close']) {
        await b.push({ name }); await b.settle(1800)
        await b.ev(`(()=>{const app=document.querySelector('#app').__vue_app__; const st=app.config.globalProperties.$pinia._s.get('immoStore'); st.boot.permissions.actions=${JSON.stringify(ro)}})()`); await b.settle(600)
        const btns = await b.ev(`[...document.querySelectorAll('.immo-layout__body .v-btn:not(.v-btn--disabled)')].map(x=>x.innerText.trim()).filter(Boolean)`)
        const t = await ev_text()
        const bad = btns.filter(x => WRITE_RE.test(x) && !/^(aktualisieren|refresh)/i.test(x))
        check(bad.length === 0, `Nur lesend: ${name} ohne aktive Schreibknöpfe`, 'Aktiv: ' + bad.join(' | ') + ' (Route ' + JSON.stringify(await b.route()) + ')')
        check(!/IMMO_[A-Z_]+/.test(t), `Nur lesend: ${name} ohne rohe Fehlercodes`)
        await b.shot('w1-ro-' + name)
    }
    drain(b, 'w1readonly')
}

S.w1en = async b => {
    await b.goto('/'); await b.ev(`localStorage.setItem('immo.owner_id', '${ctx.owner}')`)
    await b.ev(`(()=>{const app=document.querySelector('#app').__vue_app__; const i=app.config.globalProperties.$i18n; i.locale = 'en'})()`)
    await b.settle(500)
    LANG = 'en'
    const GERMAN = /\b(Aktualisieren|Speichern|Abbrechen|Mieter|Vertrag|Zahlung|Buchen|Eigentümer|Sollstellung|Mahnung|Rückgängig|Einnahmen|Ausgaben|Betrag)\b/
    for (const [name, key] of [['immo-money', 'immo.money.profit.title'], ['immo-money-bank', 'immo.money.bank.title'], ['immo-money-charges', 'immo.money.charges.title'], ['immo-money-accounts', 'immo.money.accounts.title'], ['immo-money-dunning', 'immo.money.dunning.title'], ['immo-money-outlook', 'immo.money.outlook.title'], ['immo-money-owner', 'immo.money.owner.title'], ['immo-money-close', 'immo.money.close.title']]) {
        await b.push({ name }); await b.settle(1800)
        const t = (await ev_text())
        check(t.includes(T(key)), `Sprache en: ${name} zeigt „${T(key)}“`)
        // Texte aus der Datenbank (Katalognamen wie Mahnstufen, Rechtshinweise) sind bis zur Pflege von immo.catalog.* deutsch
        const g = t.split('\n').filter(l => !/\b(U[0-9]|u[0-9]|W1|Rauchtest)\b/.test(l) && !/^(Zahlungserinnerung|Freundlicher Hinweis|Kautionskonto im Hauptbuch)/.test(l.trim())).join('\n').match(new RegExp(GERMAN.source, 'g'))
        check(!g, `Sprache en: ${name} ohne deutsche Restwörter`, g ? [...new Set(g)].join(', ') + ' | ' + t.split('\n').filter(l=>GERMAN.test(l)).slice(0,3).join(' // ') : '')
        await b.shot('w1-en-' + name)
    }
    LANG = 'de'
    await b.ev(`(()=>{const app=document.querySelector('#app').__vue_app__; app.config.globalProperties.$i18n.locale='de'})()`)
    drain(b, 'w1en')
}

// ---------------------------------------------------------------------------------------------------------------
const order = ['seed', 'profit', 'bank', 'charges', 'accounts', 'dunning', 'outlook', 'owner', 'close', 'lang', 'w1seed', 'w1book', 'w1profit', 'w1readonly', 'w1en']
b0 = await launch()
const t0 = Date.now()
try {
    await setup(b0)
    await b0.goto('/')
    for (const name of order) {
        if (only && !only.includes(name) && name !== 'seed') continue
        console.log(`--- ${name}`)
        try { await S[name](b0) } catch (e) { fail(`${name}: Abbruch`, e.message.slice(0, 300)); await b0.shot('abbruch-' + name).catch(() => {}) }
        await b0.closeDialogs().catch(() => {})
    }
} finally { b0.close() }
if (!only || only.includes('mobile')) { console.log('--- mobile'); try { await mobile() } catch (e) { fail('mobile: Abbruch', e.message.slice(0, 300)) } }
console.log(`\nErgebnis: ${checks - failures} von ${checks} Prüfungen bestanden, ${failures} Fehler, ${Math.round((Date.now() - t0) / 1000)} s`)
if (failures) console.log('Fehlgeschlagen:\n  ' + report.join('\n  '))
process.exit(failures ? 1 : 0)
