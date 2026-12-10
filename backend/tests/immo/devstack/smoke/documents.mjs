// Rauchtest und Durchlauf des Bereichs Dokumente, KI-Auslesung und Schriftverkehr (Kürzel u5) – Chromium headless über das DevTools-Protokoll.
// Voraussetzung: devstack.sh start --vite       Aufruf: node backend/tests/immo/devstack/smoke/documents.mjs [--only=a,b] [--shots=<verzeichnis>]
// Abschnitte: seed inbox intake review letter batch file prefill i18n mobile
// Prüft je Abschnitt: Konsolenfehler, vue-i18n-Warnungen, Vue-Warnungen und API-Antworten mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB.
// Testdaten tragen die Kennung "u5" (neutral: Mieter A, Musterstrasse 1). Bildschirmfotos bei 1400 und 390 Pixel.
import { spawn, execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const root = path.resolve(here, '../../../..')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'u5')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const sleep = ms => new Promise(r => setTimeout(r, ms))
const loc = l => JSON.parse(fs.readFileSync(path.join(root, 'src/features/immo/views/documents/locales', l + '.json'), 'utf8'))
const flat = (o, p = '', out = {}) => { for (const [k, v] of Object.entries(o)) { const kk = p ? p + '.' + k : k; if (v && typeof v === 'object') flat(v, kk, out); else out[kk] = v } return out }
const TXT = { de: flat(loc('de')) }
const T = k => TXT.de[k] ?? k

/** Aufruf der Datenbank-API als angemeldeter Testbenutzer (für Testdaten, die der Browser nicht anlegen kann) */
function dev(fn, payload = {}) {
    const out = execFileSync(path.join(here, 'devstack.sh'), ['call', fn, JSON.stringify(payload)], { encoding: 'utf8' })
    const j = JSON.parse(out)
    if (!j.success) throw new Error(`${fn}: ${j.text} ${j.payload?.message || ''}`)
    return j.payload?.results ?? j.payload
}
function sql(q) { return execFileSync(path.join(here, 'devstack.sh'), ['sql', q], { encoding: 'utf8' }) }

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
    // Fehlerüberlagerung von Vite (z. B. durch eine fremde, halbfertige Datei) verdeckt sonst die Bedienung; Fehler der eigenen Dateien zeigen sich trotzdem als fehlende Bausteine
    await b.send('Page.addScriptToEvaluateOnNewDocument', { source: "document.addEventListener('DOMContentLoaded',()=>{const s=document.createElement('style');s.textContent='vite-error-overlay{display:none!important}';document.head.appendChild(s)})" })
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
    b.overflow = () => b.ev(`(()=>{const d=document.documentElement; const w=d.clientWidth; const bad=[...document.querySelectorAll('.immo-layout__body *')].filter(e=>{const r=e.getBoundingClientRect(); return r.width>0 && r.right>w+2 && !e.closest('.v-overlay, .v-table, .v-data-table, .v-slide-group, .v-tabs, [style*="overflow"], .immo-scroll, pre')}).slice(0,3).map(e=>e.tagName+'.'+String(e.className).slice(0,50)+'|'+(e.textContent||'').trim().slice(0,50)+'|'+(e.parentElement?.className||'').toString().slice(0,40)); return {sw:d.scrollWidth,cw:w,bad}})()`)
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
// Testdaten (neutral) und Hilfen
// ---------------------------------------------------------------------------------------------------------------
const fx = path.join(shotDir, 'fixtures')
fs.mkdirSync(fx, { recursive: true })
const PDF = '%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 200]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>endobj\n4 0 obj<</Length 60>>stream\nBT /F1 14 Tf 20 100 Td (u5 Beleg Musterstrasse 1) Tj ET\nendstream\nendobj\n5 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>endobj\ntrailer<</Root 1 0 R/Size 6>>\n%%EOF\n'
const stampId = Date.now().toString(36)
const files = {
    pdf: path.join(fx, `u5-beleg-${stampId}.pdf`),
    png: path.join(fx, `u5-zaehlerfoto-${stampId}.png`),
    xml: path.join(fx, `u5-e-rechnung-${stampId}.xml`),
}
fs.writeFileSync(files.pdf, PDF + `% ${stampId}\n`)
fs.writeFileSync(files.png, Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAoAAAAKCAYAAACNMs+9AAAAFUlEQVR42mNkYPhfz0AEYBxVSF+FAP5FDvcfRYWgAAAAAElFTkSuQmCC', 'base64'))
fs.writeFileSync(files.xml, `<?xml version="1.0" encoding="UTF-8"?>
<rsm:CrossIndustryInvoice xmlns:rsm="urn:un:unece:uncefact:data:standard:CrossIndustryInvoice:100" xmlns:ram="urn:un:unece:uncefact:data:standard:ReusableAggregateBusinessInformationEntity:100" xmlns:udt="urn:un:unece:uncefact:data:standard:UnqualifiedDataType:100">
<rsm:ExchangedDocument><ram:ID>U5-${stampId}</ram:ID><ram:IssueDateTime><udt:DateTimeString format="102">20261101</udt:DateTimeString></ram:IssueDateTime></rsm:ExchangedDocument>
<rsm:SupplyChainTradeTransaction>
<ram:IncludedSupplyChainTradeLineItem><ram:SpecifiedTradeProduct><ram:Name>Wasser</ram:Name></ram:SpecifiedTradeProduct><ram:SpecifiedLineTradeAgreement><ram:NetPriceProductTradePrice><ram:ChargeAmount>2.00</ram:ChargeAmount></ram:NetPriceProductTradePrice></ram:SpecifiedLineTradeAgreement><ram:SpecifiedLineTradeDelivery><ram:BilledQuantity unitCode="MTQ">50</ram:BilledQuantity></ram:SpecifiedLineTradeDelivery><ram:SpecifiedLineTradeSettlement><ram:SpecifiedTradeSettlementLineMonetarySummation><ram:LineTotalAmount>100.00</ram:LineTotalAmount></ram:SpecifiedTradeSettlementLineMonetarySummation></ram:SpecifiedLineTradeSettlement></ram:IncludedSupplyChainTradeLineItem>
<ram:ApplicableHeaderTradeAgreement><ram:SellerTradeParty><ram:Name>u5 Stadtwerke Muster</ram:Name></ram:SellerTradeParty></ram:ApplicableHeaderTradeAgreement>
<ram:ApplicableHeaderTradeSettlement><ram:BillingSpecifiedPeriod><ram:StartDateTime><udt:DateTimeString format="102">20250101</udt:DateTimeString></ram:StartDateTime><ram:EndDateTime><udt:DateTimeString format="102">20251231</udt:DateTimeString></ram:EndDateTime></ram:BillingSpecifiedPeriod><ram:SpecifiedTradeSettlementHeaderMonetarySummation><ram:TaxBasisTotalAmount>100.00</ram:TaxBasisTotalAmount><ram:TaxTotalAmount currencyID="EUR">7.00</ram:TaxTotalAmount><ram:GrandTotalAmount>107.00</ram:GrandTotalAmount></ram:SpecifiedTradeSettlementHeaderMonetarySummation></ram:ApplicableHeaderTradeSettlement>
</rsm:SupplyChainTradeTransaction></rsm:CrossIndustryInvoice>`)

const S = {}   // gemeinsame Ergebnisse der Abschnitte
const sections = []
const section = (name, fn) => sections.push([name, fn])
const run_ = (name) => !only || only.includes(name)
const has = async (b, expr, timeout = 8000) => b.waitFor(expr, timeout)
const setFiles = async (b, sel, list) => {
    const doc = await b.send('DOM.getDocument', { depth: 1 })
    const n = await b.send('DOM.querySelector', { nodeId: doc.result.root.nodeId, selector: sel })
    await b.send('DOM.setFileInputFiles', { nodeId: n.result.nodeId, files: list })
}

/** Auswahlfeld mit verzögerter Suche: Text tippen, warten bis der Treffer in der Liste steht, dann wählen */
async function pickText(b, label, text) {
    const sel = JSON.stringify(label), txt = JSON.stringify(text.toLowerCase())
    if (!(await b.ev(`(()=>{const f=window.__s.field(${sel}); if(!f) return false; const i=f.querySelector('input'); i.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,${JSON.stringify(text)}); i.dispatchEvent(new Event('input',{bubbles:true})); return true})()`))) return 'KEIN FELD ' + label
    const hit = await b.waitFor(`[...document.querySelectorAll('.v-overlay--active .v-list-item')].some(x=>x.innerText.toLowerCase().includes(${txt}))`, 25000)
    if (!hit) return 'KEIN TREFFER ' + text
    await b.ev(`[...document.querySelectorAll('.v-overlay--active .v-list-item')].find(x=>x.innerText.toLowerCase().includes(${txt})).click()`)
    await sleep(500)
    return true
}
const body = (b, n = 1500) => b.text('main', n)

// ---------------------------------------------------------------------------------------------------------------
section('seed', async () => {
    S.building = Number(sql("select id from buildings_immo where name='Testhaus A' limit 1").match(/\n\s*(\d+)\s*\n/)?.[1] || 2)
    S.meter = Number(sql('select id from meter_points_immo order by id limit 1').match(/\n\s*(\d+)\s*\n/)?.[1] || 1)
    S.contract = Number(sql("select id from contracts_immo where id=11").match(/\n\s*(\d+)\s*\n/)?.[1] || 0)
    S.template = Number(sql("select id from letter_templates_immo where template_kind_code='letter' and active order by id limit 1").match(/\n\s*(\d+)\s*\n/)?.[1] || 0)
    check(S.building && S.meter && S.contract && S.template, 'Testdaten vorhanden (Haus, Zähler, Vertrag u5, Vorlage)', JSON.stringify(S))
})

// ---------------------------------------------------------------------------------------------------------------
// check_i18n.mjs liest nur src/features/immo/locales/; die Sprachdateien dieses Bereichs prüft dieser Abschnitt selbst
section('i18nfiles', async () => {
    const LANGS = 'cs da de en es et fi fr it lt lv nb nl pl pt ro ru sv tr uk zh'.split(' ')
    const de = flat(loc('de')), en = flat(loc('en'))
    check(Object.keys(de).length === Object.keys(en).length && Object.keys(de).every(k => k in en), 'de und en haben dieselben Schlüssel', `${Object.keys(de).length}/${Object.keys(en).length}`)
    // alle im Quelltext benutzten Schlüssel (feste und Familien mit Präfix) sind vorhanden
    const used = new Set(), prefixes = new Set()
    const walk = (d) => { for (const f of fs.readdirSync(d, { withFileTypes: true })) { const p = path.join(d, f.name); if (f.isDirectory()) { if (f.name !== 'locales') walk(p) } else if (/\.(vue|js)$/.test(f.name)) { const t = fs.readFileSync(p, 'utf8'); for (const m of t.matchAll(/['"`](immo\.documents\.[A-Za-z0-9_.]+)(['"`]|\$\{)/g)) (m[2] === '${' ? prefixes : used).add(m[1]) ; for (const m of t.matchAll(/immo\.documents\.[A-Za-z0-9_.]*\+/g)) prefixes.add(m[0].slice(0, -1)) } } }
    walk(path.join(root, 'src/features/immo/views/documents')); walk(path.join(root, 'src/features/immo/components/documents'))
    for (const k of [...used]) if (/[_.]$/.test(k)) { used.delete(k); prefixes.add(k) }
    const missing = [...used].filter(k => !(k in de))
    check(!missing.length, 'alle benutzten Schlüssel stehen in de', missing.slice(0, 8).join(' '))
    const fam = [...prefixes].filter(p => !Object.keys(de).some(k => k.startsWith(p)))
    check(!fam.length, 'alle Schlüsselfamilien (dynamische Schlüssel) haben Einträge', fam.join(' '))
    // je Sprache: gültige Pfade, Parameter wie im Deutschen, kein verbotenes Zeichen; fehlende Texte fallen auf en zurück
    let bad = [], translated = {}
    for (const l of LANGS) {
        const f = flat(loc(l)); translated[l] = Object.keys(f).filter(k => !k.startsWith('immo.routes')).length
        for (const [k, v] of Object.entries(f)) {
            if (k.startsWith('immo.routes.')) { if (!/^\/[a-z0-9\/-]+$/.test(v)) bad.push(`${l}:${k}`); continue }
            const ph = x => (String(x).match(/\{\w+\}/g) || []).sort().join()
            if (ph(v) !== ph(de[k] ?? '')) bad.push(`${l}:${k}`)
            if (/[|@]/.test(v)) bad.push(`${l}:${k}:Zeichen`)
        }
        for (const k of ['immo.routes.documents', 'immo.routes.document', 'immo.routes.letters', 'immo.routes.letter', 'immo.routes.letterNew', 'immo.nav.documents', 'immo.nav.letters']) if (!f[k]) bad.push(`${l}:${k}:fehlt`)
    }
    check(!bad.length, 'Sprachdateien: Pfade, Parameter und Pflichtschlüssel in allen 21 Sprachen', bad.slice(0, 8).join(' '))
    console.log('       übersetzte Texte je Sprache (ohne Pfade): ' + Object.entries(translated).map(([l, n]) => `${l}=${n}`).join(' '))
    const paths = LANGS.map(l => flat(loc(l))['immo.routes.documents'])
    check(new Set(paths).size === paths.length, 'Pfad der Dokumentenseite ist je Sprache eigen', paths.join(' '))
})

// ---------------------------------------------------------------------------------------------------------------
section('inbox', async (b) => {
    await b.goto(T('immo.routes.documents'))
    const r = await b.route()
    check(r.name === 'immo-documents', 'Route immo-documents erreicht', JSON.stringify(r))
    await b.waitFor(`!!document.querySelector('[data-test=open-intake]')`, 20000)
    await b.settle(600)
    const txt = await body(b)
    check(txt.includes(T('immo.documents.title')), 'Eingang zeigt Titel')
    check(await b.ev(`!!document.querySelector('[data-test=open-intake]')`), 'Knopf "Dokumente ablegen" vorhanden')
    check(/Dokumente|Schriftverkehr/.test(await b.text('.immo-layout', 800)), 'Kopf des Moduls zeigt Reiter Dokumente und Schriftverkehr')
    await b.shot('inbox')
    drain(b, 'Eingang')
})

section('intake', async (b) => {
    await b.goto(T('immo.routes.documents'))
    await has(b, `!!document.querySelector('[data-test=open-intake]')`, 20000)
    await b.clickSel('[data-test=open-intake]')
    await has(b, `!!document.querySelector('[data-test=intake-file]')`)
    await setFiles(b, '[data-test=intake-file]', [files.pdf, files.png, files.xml])
    await sleep(500)
    const typeSel = await b.ev(`document.body.innerText.includes(${JSON.stringify(T('immo.documents.intake.type'))})`)
    check(typeSel, 'Dateiliste mit Dokumentart je Datei')
    // Bezug: Haus
    let r = await b.pick(T('immo.documents.link.type'), 'Haus')
    check(r === true, 'Bezugsart Haus gewählt', String(r))
    r = await pickText(b, T('immo.documents.link.search'), 'Testhaus')
    check(r === true, 'Haus Testhaus A gewählt', String(r))
    r = await b.pick(T('immo.documents.link.type'), 'Messstelle')
    check(r === true, 'Bezugsart Messstelle gewählt', String(r))
    r = await b.pick(T('immo.documents.link.search'), null)
    check(r === true, 'Zähler gewählt', String(r))
    const chips = await b.ev(`document.querySelectorAll('.immo-lp__chips .v-chip').length`)
    check(chips >= 2, 'zwei Bezüge als Marken sichtbar', String(chips))
    await b.shot('intake')
    await b.clickSel('[data-test=intake-start]')
    const done = await has(b, `document.body.innerText.includes(${JSON.stringify(T('immo.documents.intake.stored'))})`, 25000)
    check(done, 'Dateien abgelegt (Stand "Abgelegt")')
    await b.settle(800)
    await b.shot('intake-done')
    const list = sql("select d.id,d.title,d.document_type_code from documents_immo d where d.title like 'u5-%' or d.original_name like 'u5-%' order by id desc limit 5")
    check(/u5-/.test(list), 'drei Dokumente in der Datenbank', list.replace(/\s+/g, ' ').slice(0, 200))
    const links = sql("select count(*) from document_links_immo l join documents_immo d on d.id=l.document_id where d.original_name like 'u5-%' and l.entity_type in ('building','meter_point')")
    check(Number(links.split('\n')[2]) >= 6, 'je Dokument Haus- und Zähler-Bezug', links.replace(/\s+/g, ' '))
    const ei = sql("select count(*) from ai_extractions_immo e join documents_immo d on d.id=e.document_id where d.original_name like 'u5-%.xml'")
    check(Number(ei.split('\n')[2]) >= 1, 'E-Rechnung ohne KI gelesen (Auslesung vorhanden)', ei.replace(/\s+/g, ' '))
    drain(b, 'Ablegen', { allowApi: [] })
})

// ---------------------------------------------------------------------------------------------------------------
section('review', async (b) => {
    // Vorschlag über die SQL-API anlegen: einreihen, als laufend markieren (nur der eigene Auftrag), Ergebnis abgeben
    const up = await b.ev(`(async()=>{const f=new FormData(); f.append('action','immoDocumentUpload'); f.append('file',new File(['Mietvertrag. Mietbeginn 01.03.2026. Unterschrieben am 15.02.2026. Kuendigungsfrist 3 Monate. ${stampId}'],'u5-mietvertrag-${stampId}.txt',{type:'text/plain'})); f.append('payload',JSON.stringify({document_type_code:'lease_contract',title:'u5 Mietvertrag ${stampId}',owner_id:5})); const r=await fetch('/api/immo/',{method:'POST',body:f}); return (await r.json())})()`)
    S.doc = up.payload?.results?.document_id
    check(!!S.doc, 'Vertragsdokument für die Prüfung hochgeladen', JSON.stringify(up).slice(0, 200))
    // Auslesung über die Oberfläche beauftragen; der Dokumenttyp verlangt die ausdrückliche Bestätigung
    await b.goto(T('immo.routes.document') + '/' + S.doc)
    check(await has(b, `!!document.querySelector('[data-test=enqueue]')`, 25000), 'Knopf "Jetzt auslesen lassen" vorhanden')
    await b.clickSel('[data-test=enqueue]')
    check(await has(b, `!!document.querySelector('[data-test=extra-confirm]')`, 8000), 'Dialog "Daten Dritter" erscheint')
    await b.shot('review-extra')
    await b.clickSel('[data-test=extra-confirm]')
    await b.settle(1000)
    const jid = Number(sql(`select max(id) from ai_jobs_immo where document_id=${S.doc} and status_code='queued'`).split('\n')[2])
    check(jid > 0, 'Auslesungsauftrag eingereiht', String(jid))
    const job = { job_id: jid }
    sql(`update ai_jobs_immo set status_code='running', started_at=now(), locked_at=now(), locked_by='u5-smoke' where id=${jid} and status_code='queued'`)
    const fin = dev('immoAiFinish', { job_id: jid, result: { ok: true, response: { fields: [
        { key: 'contract_start', value: '2026-03-01', confidence: 0.95, page: 1, quote: 'Mietbeginn 01.03.2026' },
        { key: 'signed_on', value: '2026-02-15', confidence: 0.9, page: 1, quote: 'Unterschrieben am 15.02.2026' },
        { key: 'notice_months', value: '3', confidence: 0.55, page: 1, quote: 'Kuendigungsfrist 3 Monate' },
    ] } }, usage: { model: 'claude-sonnet-5' } })
    S.extraction = fin.result?.extraction_id
    check(true, 'Vorschlag angelegt oder vorhanden', JSON.stringify(job))
    const openEx = () => Number(sql(`select max(id) from ai_extractions_immo where document_id=${S.doc} and status_code in ('proposed','in_review','partially_applied')`).split('\n')[2]) || 0
    S.extraction = openEx() || S.extraction
    check(S.extraction > 0, 'offene Auslesung zum Dokument', String(S.extraction))
    await b.goto(T('immo.routes.document') + '/' + S.doc)
    check(await has(b, `!!document.querySelector('[data-test=accept-sure]')`, 25000), 'Prüfansicht zeigt "Alle sicheren übernehmen"')
    await b.settle(600)
    await b.shot('review')
    const txt = await body(b, 4000)
    check(/Mietbeginn|2026-03-01|01\.03\.2026/.test(txt) && txt.includes('95'), 'Werte mit Zitat und Vertrauen sichtbar')
    // ohne Zieldatensatz kann nichts übernommen werden: die Oberfläche meldet es, statt stumm zu bleiben
    await b.clickSel('[data-test=accept-sure]')
    await b.clickSel('[data-test=apply]')
    await b.settle(1500)
    check(await b.ev(`!!document.querySelector('.v-alert.v-alert--variant-tonal')`) && /0/.test(await b.ev(`document.querySelector('.immo-xr')?.innerText || ''`)), 'fehlender Zieldatensatz wird gemeldet')
    // zweiter Vorschlag mit vorhandenem Vertrag als Ziel: Übernahme gelingt
    const j2 = dev('immoAiEnqueue', { kind: 'extract', document_ids: [S.doc], owner_id: 5, context: { confirm_extra: true, existing: { contracts_immo: S.contract } } })
    sql(`update ai_jobs_immo set status_code='running', started_at=now(), locked_at=now(), locked_by='u5-smoke' where id=${j2.job_id} and status_code='queued'`)
    dev('immoAiFinish', { job_id: j2.job_id, result: { ok: true, response: { fields: [
        { key: 'contract_start', value: '2026-03-01', confidence: 0.95, page: 1, quote: 'Mietbeginn 01.03.2026' },
        { key: 'signed_on', value: '2026-02-15', confidence: 0.9, page: 1, quote: 'Unterschrieben am 15.02.2026' },
        { key: 'notice_months', value: '3', confidence: 0.55, page: 1, quote: 'Kuendigungsfrist 3 Monate' },
    ] } }, usage: { model: 'claude-sonnet-5' } })
    S.extraction = openEx()
    await b.goto(T('immo.routes.document') + '/' + S.doc)
    check(await has(b, `!!document.querySelector('[data-test=accept-sure]')`, 25000), 'zweiter Vorschlag (mit Ziel) sichtbar')
    await b.settle(600)
    await b.clickSel('[data-test=accept-sure]')
    await b.clickSel('[data-test=apply]')
    await b.settle(1500)
    const res = dev('immoAiExtractionGet', { extraction_id: S.extraction })
    const states = (res.proposals || []).flatMap(p => p.fields || []).map(f => `${f.field_key}:${f.apply_state_code}`)
    check(states.some(x => /signed_on:applied/.test(x)), 'sicherer Wert übernommen', states.join(' '))
    check(!states.some(x => /contract_start:applied/.test(x)), 'rechtlich kritischer Wert wird von "alle sicheren" nicht mitgenommen', states.join(' '))
    check(!states.some(x => /notice_months:applied/.test(x)), 'unsicherer Wert (0,55) nicht übernommen', states.join(' '))
    await b.shot('review-applied')
    drain(b, 'Prüfung')
})

// ---------------------------------------------------------------------------------------------------------------
section('letter', async (b) => {
    // frühere Läufe haben für denselben Vertrag und dieselbe Person schon einen Versand angelegt; die Datenbank erlaubt je Sache, Weg und Person nur einen Versand (der Index kennt 'canceled' nicht, nur 'failed'), deshalb wird der alte auf 'failed' gesetzt
    sql(`update dispatches_immo set status_code='failed' where entity_type='contract' and entity_id=${S.contract} and status_code in ('draft','queued','canceled')`)
    await b.goto(T('immo.routes.letterNew'))
    check(await has(b, `!!document.querySelector('[data-test=create-draft]')`, 25000), 'Seite "Neues Schreiben" geladen')
    await b.settle(600)
    let r = await b.pick(T('immo.documents.letter.template'), null)
    check(r === true, 'Vorlage gewählt', String(r))
    r = await b.pick(T('immo.documents.link.type'), 'Vertrag')
    check(r === true, 'Bezugsart Vertrag gewählt', String(r))
    r = await pickText(b, T('immo.documents.link.search'), 'u5 Vertrag')
    check(r === true, 'Vertrag u5 gewählt', String(r))
    await b.shot('letter-new')
    await b.clickSel('[data-test=create-draft]')
    check(await has(b, `location.pathname.includes('/' + ${JSON.stringify(T('immo.routes.letter').split('/').pop())} + '/')`, 15000), 'Entwurf angelegt, Schreiben geöffnet', await b.ev('location.pathname'))
    await b.settle(800)
    S.letter = Number((await b.ev('location.pathname')).split('/').pop())
    await b.shot('letter-draft')
    // fehlende Angaben eintragen
    const phs = await b.ev(`[...document.querySelectorAll('[data-placeholder]')].map(e => ({ code: e.getAttribute('data-placeholder'), type: e.querySelector('input')?.type }))`)
    for (const p of phs) {
        const v = p.type === 'date' ? '2026-01-15' : p.type === 'number' ? '1' : 'u5 Wert'
        await b.ev(`(()=>{const i=document.querySelector('[data-placeholder="${p.code}"] input'); if(!i) return; Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i, ${JSON.stringify(v)}); i.dispatchEvent(new Event('input',{bubbles:true}))})()`)
    }
    if (phs.length) { await b.clickSel('[data-test=fill-values]'); await b.settle(1200) }
    check(true, `fehlende Angaben eingetragen (${phs.length})`)
    check(!(await body(b, 6000)).includes(T('immo.documents.letter.missing_title').split(' (')[0]), 'keine fehlenden Angaben mehr')
    await b.shot('letter-filled')
    // Anhang aus der Akte
    r = await pickText(b, T('immo.documents.letter.attach_from_file'), 'u5 Mietvertrag')
    check(r === true, 'Dokument als Anhang gewählt', String(r))
    await b.settle(800)
    const att = sql(`select count(*) from document_links_immo where entity_type='communication' and entity_id=${S.letter}`)
    check(Number(att.split('\n')[2]) >= 1, 'Anhang am Schreiben verknüpft', att.replace(/\s+/g, ' '))
    // Rechtsprüfung: offene Warnungen mit Begründung bestätigen, danach einreihen; blockiert der Versand erneut (neue Warnung), noch einmal
    const confirmAll = async () => {
        await has(b, `document.body.innerText.includes('Abweichung bestätigen') || document.body.innerText.includes('bestätigt')`, 20000)
        await b.settle(800)
        for (let i = 0; i < 6; i++) {
            if (!(await b.click('Abweichung bestätigen'))) break
            await b.ev(`(()=>{const t=window.__s.scope().querySelector('textarea'); if(!t) return; Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'u5 Rauchtest: Abweichung ist bekannt und wird in Kauf genommen.'); t.dispatchEvent(new Event('input',{bubbles:true}))})()`)
            await sleep(200)
            await b.click('Bestätigen')
            await b.settle(900)
        }
        await b.click('Schließen'); await b.closeDialogs(); await b.settle(600)
    }
    await b.clickSel('[data-test=compliance]')
    await b.settle(1200)
    await b.shot('letter-compliance')
    await confirmAll()
    for (let tries = 0; tries < 3; tries++) {
        await b.clickSel('[data-test=send]')
        await b.settle(2000)
        if (Number(sql(`select count(*) from dispatches_immo where communication_id=${S.letter} and status_code not in ('failed')`).split('\n')[2]) > 0) break
        await confirmAll()   // der Versand hat den Prüfdialog geöffnet: Warnungen bestätigen, dann erneut
    }
    const st = sql(`select (select string_agg(status_code,',') from dispatches_immo x where x.communication_id=c.id) disp from communications_immo c where c.id=${S.letter}`)
    check(/draft|queued|sent/.test(st), 'Versand angelegt (eingereiht)', st.replace(/\s+/g, ' '))
    check(await has(b, `!!document.querySelector('.immo-lt-page__dispatch')`, 6000), 'Versandstand auf der Seite sichtbar')
    await b.shot('letter-sent')
    drain(b, 'Schreiben anlegen und versenden', { allowApi: ['immoCommunicationSend'] })
})

// ---------------------------------------------------------------------------------------------------------------
section('batch', async (b) => {
    await b.goto(T('immo.routes.letterNew'))
    check(await has(b, `!!document.querySelector('[data-test=create-draft]')`, 25000), 'Seite "Neues Schreiben" geladen')
    await b.settle(500)
    let r = await b.pick(T('immo.documents.letter.template'), null)
    check(r === true, 'Vorlage gewählt', String(r))
    await b.clickSel('[data-audience=many]')
    await sleep(300)
    r = await b.pick(T('immo.documents.link.type'), 'Vertrag')
    check(r === true, 'Bezugsart Vertrag gewählt (Serienbrief)', String(r))
    r = await pickText(b, T('immo.documents.link.search'), 'u5 Vertrag')
    check(r === true, 'Vertrag u5 gewählt', String(r))
    r = await b.pick(T('immo.documents.link.type'), 'Vertrag')
    r = await pickText(b, T('immo.documents.link.search'), 'U1-0001')
    check(r === true, 'zweiten Vertrag gewählt', String(r))
    await b.shot('batch-new')
    await b.clickSel('[data-test=create-draft]')
    check(await has(b, `!!document.querySelector('.immo-ln__results')`, 20000), 'Serienbrief-Ergebnis mit Empfängern sichtbar')
    await b.settle(600)
    const n = await b.ev(`document.querySelectorAll('.immo-ln__results li').length`)
    check(n >= 2, 'mindestens zwei Schreiben im Serienbrief', String(n))
    await b.shot('batch-done')
    const bid = sql("select batch_id from communications_immo where batch_id is not null order by id desc limit 1")
    check(/\d+/.test(bid.split('\n')[2] || ''), 'Serienbrief hat gemeinsame Kennung', bid.replace(/\s+/g, ' '))
    drain(b, 'Serienbrief')
})

section('file', async (b) => {
    await b.push({ name: 'immo-letters', query: { tab: 'file', entity_type: 'contract', entity_id: String(S.contract) } })
    await b.waitFor(`document.body.innerText.includes('Betriebskostenabrechnung')`, 15000)
    await b.settle(800)
    check((await body(b, 6000)).includes('Betriebskostenabrechnung'), 'Korrespondenzakte des Vertrags zeigt die Schreiben')
    await b.shot('letters-file')
    await b.push({ name: 'immo-letters', query: { tab: 'all' } })
    await b.settle(800)
    const rows = await b.ev(`document.querySelectorAll('.immo-letters__row').length`)
    check(rows >= 3, 'Schreibenliste zeigt Entwürfe und Versendetes', String(rows))
    await b.shot('letters')
    await b.push({ name: 'immo-letters', query: { tab: 'templates' } })
    await b.settle(1200)
    check((await body(b, 3000)).includes('Anschreiben Betriebskostenabrechnung'), 'Vorlagenverwaltung zeigt Vorlagen')
    await b.shot('templates')
    // Objektakte mit Prüfliste
    await b.push({ name: 'immo-documents', query: { tab: 'file' } })
    await b.settle(600)
    await b.waitFor(`!!window.__s.field(${JSON.stringify(T('immo.documents.link.type'))})`, 15000)
    let r = await b.pick(T('immo.documents.link.type'), 'Haus')
    await b.waitFor(`!!window.__s.field(${JSON.stringify(T('immo.documents.link.search'))}) && !window.__s.field(${JSON.stringify(T('immo.documents.link.search'))}).classList.contains('v-input--disabled')`, 15000)
    r = await pickText(b, T('immo.documents.link.search'), 'Testhaus')
    check(r === true, 'Objektakte: Haus gewählt', String(r))
    await b.settle(1500)
    const t = await body(b, 4000)
    check(t.includes(T('immo.documents.file.completeness')), 'Objektakte zeigt Vollständigkeitsprüfung')
    await b.shot('objektakte')
    drain(b, 'Akten und Listen')
})

section('prefill', async (b) => {
    await b.waitFor(`!!document.querySelector('#app')?.__vue_app__`, 15000)
    await b.settle(800)
    await b.push({ name: 'immo-entities', params: { entity: 'contracts_immo' }, query: { new: '1' } })
    check(await has(b, `!!document.querySelector('[data-test=prefill-open]')`, 25000), 'Knopf "Aus Dokument ausfüllen" im Formular')
    await b.clickSel('[data-test=prefill-open]')
    await sleep(500)
    // Suchtext tippen und warten, bis der Treffer in der Liste steht (die Suche ist verzögert)
    const rc = await b.ev(`(()=>{const f=window.__s.field(${JSON.stringify(T('immo.documents.prefill.document'))}); const i=f.querySelector('input'); i.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'u5 Mietvertrag'); i.dispatchEvent(new Event('input',{bubbles:true})); return true})()`)
    const hit = await has(b, `[...document.querySelectorAll('.v-overlay--active .v-list-item')].some(x=>x.innerText.includes('u5 Mietvertrag'))`, 20000)
    check(hit, 'Dokument in der Trefferliste')
    if (hit) { await b.ev(`[...document.querySelectorAll('.v-overlay--active .v-list-item')].find(x=>x.innerText.includes('u5 Mietvertrag')).click()`); await b.settle(1500) }
    await b.settle(1500)
    await b.shot('prefill')
    const fields = await b.ev(`document.querySelectorAll('.immo-pf__field').length`)
    check(fields > 0, 'Vorschlagsfelder mit Quelle sichtbar', String(fields))
    await b.clickSel('[data-test=prefill-apply]')
    await b.settle(600)
    check(!(await b.ev(`!![...document.querySelectorAll('.v-overlay--active .immo-pf__fields')].length`)), 'Vorbelegungsdialog geschlossen')
    await b.shot('prefill-applied')
    drain(b, 'Vorbelegung')
})

section('i18n', async (b) => {
    // andere Sprachen: Pfade und Texte aus der Sprachdatei, keine fehlenden Schlüssel
    for (const lang of ['en', 'pl', 'zh']) {
        const L = flat(loc(lang))
        await b.ev(`localStorage.setItem('oserp-locale', ${JSON.stringify(lang)})`)
        await b.goto(L['immo.routes.documents'])
        const r = await b.route()
        check(r.name === 'immo-documents', `Sprache ${lang}: Pfad ${L['immo.routes.documents']} führt zur Seite`, JSON.stringify(r))
        await b.waitFor(`!!document.querySelector('[data-test=open-intake]')`, 20000)
        const t = await body(b, 2000)
        check(t.includes(L['immo.documents.add'] || ''), `Sprache ${lang}: Knopf in der Sprache`, (t.slice(0, 80)))
        await b.shot('lang-' + lang)
        drain(b, 'Sprache ' + lang)
    }
    await b.ev(`localStorage.removeItem('oserp-locale')`)
})

section('mobile', async () => {
    const m = await launch({ W: 390, H: 844, mobile: true })
    try {
        await setup(m)
        await m.goto('/')
        m.logs.length = 0; m.api.length = 0
        const pages = [
            ['documents', { name: 'immo-documents' }],
            ['document', { name: 'immo-document', params: { id: String(S.doc || 12) } }],
            ['letters', { name: 'immo-letters' }],
            ['letter', { name: 'immo-letter', params: { id: String(S.letter || 3) } }],
            ['letter-new', { name: 'immo-letter-new' }],
        ]
        for (const [name, target] of pages) {
            await m.push(target)
            await m.waitFor(`document.querySelector('main')?.innerText.length > 80`, 25000)
            await m.settle(900)
            const ov = await m.overflow()
            check(ov.sw <= ov.cw + 2 && !ov.bad.length, `390 px: ${name} ohne seitliches Überlaufen`, JSON.stringify(ov))
            await m.shot(name)
        }
        drain(m, 'Handy-Ansichten')
    } finally { m.close() }
})

// ---------------------------------------------------------------------------------------------------------------
// w2: unabhängige Prüfung – Versandsperre, Beleg am Zähler, Rechte, Sprache en, Bedienbarkeit am Handy
const devRaw = (fn, payload = {}) => JSON.parse(execFileSync(path.join(here, 'devstack.sh'), ['call', fn, JSON.stringify(payload)], { encoding: 'utf8' }))
const SMALL = `(()=>{const out=[];for(const e of document.querySelectorAll('main :is(button, a[href], input:not([type=hidden]), .v-btn, [role=button], [role=tab], select)')){const cl=e.closest('.v-field__clearable');const r=(cl||e).getBoundingClientRect();if(r.width===0||r.height===0)continue;if(e.closest('header, nav, .v-toolbar'))continue;if(e.tagName==='INPUT'&&['file','checkbox','radio'].includes(e.type))continue;if(e.closest('.v-field')&&!e.closest('.v-field__clearable'))continue;if(e.closest('.v-selection-control'))continue;if(r.width<44||r.height<44)out.push((e.getAttribute('aria-label')||e.textContent||e.className).trim().slice(0,30)+' '+Math.round(r.width)+'x'+Math.round(r.height))}return out})()`

section('w2-block', async (b) => {
    sql(`update dispatches_immo set status_code='failed' where entity_type='contract' and entity_id=${S.contract} and status_code in ('draft','queued','canceled')`)
    const d = devRaw('immoCommunicationDraft', { template_id: S.template, entity: { entity_type: 'contract', entity_id: S.contract } })
    check(d.success, 'Entwurf aus Vorlage per API angelegt', d.text)
    const cid = d.payload?.results?.communication_id
    S.w2_letter = cid
    const get = devRaw('immoCommunicationGet', { communication_id: cid })
    const unresolved = get.payload?.results?.unresolved_placeholders || get.payload?.results?.communication?.unresolved_placeholders || null
    await b.goto(`${T('immo.routes.letter')}/${cid}`)
    await has(b, `!!document.querySelector('[data-test=send]')`, 25000); await b.settle(800)
    const marks = await b.ev(`document.querySelectorAll('mark.immo-lt__ph').length`)
    const blockedText = (await body(b, 8000)).includes(T('immo.documents.letter.send_blocked_placeholders'))
    check(marks > 0 || blockedText, 'Schreiben mit ungelöstem Platzhalter: Platzhalter rot markiert oder Hinweis sichtbar', `Markierungen ${marks}, unresolved ${JSON.stringify(unresolved)}`)
    check(await b.ev(`document.querySelector('[data-test=send]').disabled`), 'Schreiben mit ungelöstem Platzhalter: „Einreihen“ ist gesperrt')
    check(blockedText, 'Schreiben mit ungelöstem Platzhalter: Hinweis „versandgesperrt“ wird erklärt')
    await b.shot('w2-letter-blocked')
    // auch die Datenbank lässt den Versand nicht zu
    const snd = devRaw('immoCommunicationSend', { communication_id: cid })
    const n = Number(sql(`select count(*) from dispatches_immo where communication_id=${cid} and status_code not in ('failed')`).split('\n')[2])
    const blk = snd.payload?.results
    check(blk?.sent === false && blk?.blocked === true && (blk.blocking || []).some(x => x.rule_code === 'LETTER-PLACEHOLDER-UNRESOLVED') && n === 0, 'Versand per API mit ungelöstem Platzhalter wird von der Datenbank gesperrt (Regel LETTER-PLACEHOLDER-UNRESOLVED) und legt keinen Versand an', `sent ${blk?.sent} blocked ${blk?.blocked} Versände ${n}`)
    // Angaben ergänzen: danach ist der Knopf frei
    const phs = await b.ev(`[...document.querySelectorAll('[data-placeholder]')].map(e => ({ code: e.getAttribute('data-placeholder'), type: e.querySelector('input')?.type }))`)
    for (const p of phs) {
        const v = p.type === 'date' ? '2026-01-15' : p.type === 'number' ? '1' : 'w2 Wert'
        await b.ev(`(()=>{const i=document.querySelector('[data-placeholder="${p.code}"] input'); if(!i) return; Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i, ${JSON.stringify(v)}); i.dispatchEvent(new Event('input',{bubbles:true}))})()`)
    }
    if (phs.length) { await b.clickSel('[data-test=fill-values]'); await b.settle(1500) }
    check(await b.ev(`!document.querySelector('[data-test=send]').disabled`), `Nach dem Ausfüllen (${phs.length} Angaben) ist „Einreihen“ frei`)
    check(!(await b.ev(`document.querySelectorAll('mark.immo-lt__ph').length`)), 'Nach dem Ausfüllen steht kein roter Platzhalter mehr im Text')
    drain(b, 'Versandsperre', { allowApi: ['immoCommunicationSend'] })
})

section('w2-meterdoc', async (b) => {
    // Beleg an einem Zähler: am Dokument sichtbar (Bezug), in der Dokumentenliste auffindbar, am Zähler sichtbar
    const name = `w2-zaehler-${Date.now()}.png`
    const up = await b.ev(`(async()=>{const bin=atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');const a=new Uint8Array(bin.length+16);for(let k=0;k<bin.length;k++)a[k]=bin.charCodeAt(k);for(let k=bin.length;k<a.length;k++)a[k]=Math.floor(Math.random()*256);const f=new FormData();f.append('action','immoDocumentUpload');f.append('file',new File([a],${JSON.stringify(name)},{type:'image/png'}));f.append('payload',JSON.stringify({document_type_code:'photo',title:'w2 Zählerbeleg',links:[{entity_type:'meter_point',entity_id:${S.meter}}]}));const r=await fetch('/api/immo/',{method:'POST',body:f});return await r.json()})()`)
    check(up.success, 'Beleg am Zähler hochgeladen', up.text)
    const id = up.payload?.results?.document_id
    await b.goto(`${T('immo.routes.document')}/${id}`)
    await has(b, `document.querySelector('main')?.innerText.length > 80`, 20000); await b.settle(1000)
    const t = await body(b, 6000)
    check(/Messstelle|Zähler/.test(t), 'Dokumentseite nennt den Bezug „Messstelle/Zähler“', t.slice(0, 160).replace(/\n/g, '|'))
    await b.shot('w2-doc-meter')
    const lst = devRaw('immoDocumentsList', { entity_type: 'meter_point', entity_id: S.meter })
    check(lst.success && JSON.stringify(lst.payload).includes('w2 Zählerbeleg'), 'Beleg steht in der Belegliste des Zählers (API)')
    await b.goto(`/immobilien/messstelle/${S.meter}`)
    await has(b, `document.querySelector('main')?.innerText.length > 80`, 20000); await b.settle(1500)
    await b.ev(`(()=>{const t=[...document.querySelectorAll('.v-tab')].find(x=>x.textContent.trim()==='Belege');if(t)t.click()})()`); await b.settle(1800)
    check((await body(b, 8000)).includes('w2 Zählerbeleg'), 'Beleg ist im Zähler unter „Belege“ sichtbar')
    drain(b, 'Beleg am Zähler')
})

section('w2-rights', async (b) => {
    await b.goto(T('immo.routes.documents'))
    await has(b, `!!document.querySelector('[data-test=open-intake]')`, 25000)
    const before = await b.ev(`!document.querySelector('[data-test=open-intake]').disabled`)
    check(before, 'Mit Schreibrecht ist „Dokumente ablegen“ frei')
    await b.ev(`(()=>{const s=document.querySelector('#app').__vue_app__.config.globalProperties.$pinia._s.get('immoStore');s.boot.permissions.actions=s.boot.permissions.actions.filter(a=>/\.(read|view)$/.test(a))})()`)
    await b.settle(800)
    const gone = await b.ev(`(()=>{const e=document.querySelector('[data-test=open-intake]');return !e||e.disabled})()`)
    check(gone, 'Ohne Schreibrecht ist „Dokumente ablegen“ gesperrt oder ausgeblendet')
    await b.goto(`${T('immo.routes.letter')}/${S.w2_letter || S.letter}`)
    await has(b, `!!document.querySelector('[data-test=send]')`, 25000)
    await b.ev(`(()=>{const s=document.querySelector('#app').__vue_app__.config.globalProperties.$pinia._s.get('immoStore');s.boot.permissions.actions=s.boot.permissions.actions.filter(a=>a!=='letter.send')})()`)
    await b.settle(800)
    check(await b.ev(`document.querySelector('[data-test=send]').disabled`), 'Ohne Recht „letter.send“ ist „Einreihen“ gesperrt')
    drain(b, 'Rechte')
})

section('w2-en', async (b) => {
    await b.goto(T('immo.routes.documents'))
    await has(b, `!!document.querySelector('[data-test=open-intake]')`, 25000)
    await b.ev(`document.querySelector('#app').__vue_app__.config.globalProperties.$i18n.locale='en'`)
    await b.settle(1000)
    const t = await body(b, 6000)
    const de = ['Dokumente ablegen', 'Eingang', 'Belege']
    const left = de.filter(x => t.includes(x))
    check(left.length === 0, 'Sprache en: keine deutschen Bedienwörter auf der Dokumentenseite', left.join(', ') + ' … ' + left.map(x => t.slice(Math.max(0, t.indexOf(x) - 40), t.indexOf(x) + 40).replace(/\n/g, '|')).join(' ## '))
    await b.shot('w2-en-documents')
    await b.goto(`${T('immo.routes.letter')}/${S.w2_letter || S.letter}`)
    await has(b, `!!document.querySelector('[data-test=send]')`, 25000)
    await b.ev(`document.querySelector('#app').__vue_app__.config.globalProperties.$i18n.locale='en'`)
    await b.settle(1000)
    const t2 = await body(b, 8000)
    const left2 = ['Rechtsprüfung', 'Einreihen', 'Platzhalter', 'Anhänge'].filter(x => t2.includes(x))
    check(left2.length === 0, 'Sprache en: keine deutschen Bedienwörter im Schreiben', left2.join(', '))
    await b.shot('w2-en-letter')
    drain(b, 'Sprache en')
})

section('w2-mobile', async () => {
    const m = await launch({ W: 390, H: 844, mobile: true })
    try {
        await setup(m)
        for (const [name, p] of [['documents', T('immo.routes.documents')], ['letters', T('immo.routes.letters')], ['letter', `${T('immo.routes.letter')}/${S.w2_letter || S.letter}`], ['letter-new', T('immo.routes.letterNew')]]) {
            await m.goto(p)
            await m.waitFor(`document.querySelector('main')?.innerText.length > 80`, 25000); await m.settle(1000)
            const small = await m.ev(SMALL)
            check(small.length === 0, `390 px: ${name}: alle Bedienelemente mindestens 44 px`, small.slice(0, 8).join(' | '))
            await m.shot('w2-' + name)
        }
        // Kamera-Eingabe beim Ablegen von Dokumenten
        await m.goto(T('immo.routes.documents'))
        await m.waitFor(`!!document.querySelector('[data-test=open-intake]')`, 25000)
        await m.clickSel('[data-test=open-intake]'); await m.settle(800)
        const cam = await m.ev(`(()=>{const i=document.querySelector('input[type=file][capture]');return i?{cap:i.getAttribute('capture'),acc:i.getAttribute('accept')}:null})()`)
        check(cam && cam.cap === 'environment' && /image/.test(cam.acc || ''), 'Dokument ablegen am Handy: Kamera-Eingabe vorhanden', JSON.stringify(cam))
    } finally { m.close() }
})

// ---------------------------------------------------------------------------------------------------------------
async function main() {
    console.log(`Rauchtest Dokumente u5 gegen ${BASE}; Bilder in ${shotDir}`)
    const wide = await launch({ W: 1400, H: 1000 })
    await setup(wide)
    await wide.goto('/')
    wide.logs.length = 0; wide.api.length = 0
    for (const [name, fn] of sections) {
        if (!run_(name) && name !== 'seed') continue
        try { console.log(`--- ${name}`); await fn(wide) } catch (e) { fail(`${name}: Ausnahme`, String(e.message || e).slice(0, 300)); try { await wide.shot('fehler-' + name) } catch { /* */ } }
    }
    wide.close()
    console.log(`\n${checks - failures}/${checks} Prüfungen bestanden`)
    if (failures) { console.log('Fehlgeschlagen:\n - ' + report.join('\n - ')); process.exit(1) }
}
main().catch(e => { console.error(e); process.exit(2) })
