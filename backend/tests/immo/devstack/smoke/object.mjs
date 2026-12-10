// Rauchtest der Objektakte mit Fachreitern (Kürzel u8): Haus, Einheit, Grundstück, Eigentümer mit Verträgen, Zählern, Abrechnungen, Lieferverträgen, Ergebnis und Dokumenten.
// Voraussetzung: devstack.sh start --vite       Aufruf: node backend/tests/immo/devstack/smoke/object.mjs [--only=a,b] [--shots=<verzeichnis>]
// Abschnitte: seed building unit plot owner mobile
// Prüft je Abschnitt: Konsolenfehler, vue-i18n-Warnungen, Vue-Warnungen und API-Antworten mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB.
// Testdaten tragen die Kennung "U8" (neutral, Musterweg 8); Wegwerfverträge der Abschnitte werden am Ende auf "storniert" gesetzt, damit Wiederholungen grün bleiben. Bildschirmfotos bei 1400 und 390 Pixel.
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { makeApi } from './meters-fixture.mjs'
import { seedTariff } from './tariff-fixture.mjs'

const here = path.dirname(fileURLToPath(import.meta.url))
const root = path.resolve(here, '../../../../..')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'ui', 'object')
const profBase = path.join(SCRATCH, 'u8', 'profile-object')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const sleep = ms => new Promise(r => setTimeout(r, ms))
const loc = l => JSON.parse(fs.readFileSync(path.join(root, 'src/features/immo/views/tariff/locales', l + '.json'), 'utf8'))
const flat = (o, p = '', out = {}) => { for (const [k, v] of Object.entries(o)) { const kk = p ? p + '.' + k : k; if (v && typeof v === 'object') flat(v, kk, out); else out[kk] = v } return out }
const TXT = { ...flat(JSON.parse(fs.readFileSync(path.join(root, 'src/features/immo/locales/de.json'), 'utf8'))), ...flat(JSON.parse(fs.readFileSync(path.join(root, 'src/features/immo/views/nav/locales/de.json'), 'utf8'))), ...flat(loc('de')) }
const T = k => TXT[k] ?? TXT['immo.' + k] ?? k

let failures = 0, checks = 0
const report = []
const ok = (n, d = '') => { checks++; console.log(`OK     ${n}${d ? '  ' + d : ''}`) }
const fail = (n, d = '') => { checks++; failures++; report.push(n); console.log(`FEHLER ${n}${d ? '  ' + d : ''}`) }
const check = (c, n, d = '') => (c ? ok(n) : fail(n, d)) || c

const api = makeApi()
const BAD_API = /IMMO_INTERNAL|IMMO_FUNCTION_UNKNOWN|IMMO_DB/

async function launch({ W = 1400, H = 1000, mobile = false } = {}) {
    const port = 9400 + Math.floor(Math.random() * 500)
    const prof = path.join(profBase, String(port))
    fs.mkdirSync(prof, { recursive: true })
    const proc = spawn(CHROME, ['--headless=new', '--no-sandbox', '--disable-gpu', `--remote-debugging-port=${port}`, `--window-size=${W},${H}`, `--user-data-dir=${prof}`, 'about:blank'], { stdio: 'ignore' })
    let targets
    for (let i = 0; i < 60; i++) { try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); break } catch { await sleep(200) } }
    const page = targets.find(t => t.type === 'page')
    const ws = new WebSocket(page.webSocketDebuggerUrl)
    await new Promise(r => (ws.onopen = r))
    let id = 0; const pend = {}
    const b = { logs: [], apierr: [], W, H, mobile }
    const reqs = {}
    const send = (method, params = {}) => new Promise(r => { const i = ++id; pend[i] = r; ws.send(JSON.stringify({ id: i, method, params })) })
    ws.onmessage = m => {
        const d = JSON.parse(m.data)
        if (d.id && pend[d.id]) { pend[d.id](d); delete pend[d.id]; return }
        const p = d.params
        if (d.method === 'Runtime.consoleAPICalled' && ['error', 'warning', 'assert'].includes(p.type)) b.logs.push({ type: p.type, txt: p.args.map(a => a.value ?? a.description ?? '').join(' ').slice(0, 400) })
        else if (d.method === 'Runtime.exceptionThrown') b.logs.push({ type: 'exception', txt: (p.exceptionDetails.exception?.description || p.exceptionDetails.text || '').slice(0, 500) })
        else if (d.method === 'Network.requestWillBeSent' && /\/api\//.test(p.request.url)) reqs[p.requestId] = p.request.postData || ''
        else if (d.method === 'Network.loadingFinished' && reqs[p.requestId] !== undefined) {
            const rid = p.requestId; const post = reqs[rid]; delete reqs[rid]
            send('Network.getResponseBody', { requestId: rid }).then(r => {
                try {
                    const j = JSON.parse(r.result.body)
                    let fn = ''; try { fn = JSON.parse(post).fn || '' } catch { /* Upload */ }
                    if (j.success === false) b.apierr.push({ fn, text: j.text, msg: (j.payload?.message || '').slice(0, 160) })
                } catch { /* Datei */ }
            }).catch(() => {})
        }
    }
    b.send = send
    b.ws = ws
    b.ev = async expr => {
        const r = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })
        if (r.result?.exceptionDetails) throw new Error('Auswertung: ' + (r.result.exceptionDetails.exception?.description || r.result.exceptionDetails.text).slice(0, 300))
        return r.result?.result?.value
    }
    await send('Runtime.enable'); await send('Page.enable'); await send('Network.enable'); await send('Log.enable')
    await send('Network.setCookie', { name: api.ck.name, value: api.ck.value, domain: '127.0.0.1', path: '/' })
    await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: mobile ? 2 : 1, mobile })
    if (mobile) await send('Emulation.setTouchEmulationEnabled', { enabled: true })
    b.goto = async url => { b.logs.length = 0; b.apierr.length = 0; await send('Page.navigate', { url: BASE + url }); await sleep(1200); const t0 = Date.now(); while (Date.now() - t0 < 60000 && /Bitte warten/.test((await b.ev('document.body.innerText')) || '')) await sleep(500); const m = () => b.ev("(document.querySelector('.immo-layout__body, main')||document.body).innerText.length"); const t1 = Date.now(); while (Date.now() - t1 < 60000 && (await m()) < 60) await sleep(500); await sleep(1500) }
    b.waitFor = async (sel, ms = 8000) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { if (await b.ev(`!!document.querySelector(${JSON.stringify(sel)})`)) return true; await sleep(200) } return false }
    b.shot = async name => { const r = await send('Page.captureScreenshot', { format: 'png' }); fs.writeFileSync(path.join(shotDir, name + '.png'), Buffer.from(r.result.data, 'base64')) }
    b.click = sel => b.ev(`(()=>{const e=document.querySelector(${JSON.stringify(sel)});if(!e)return false;e.scrollIntoView({block:'center'});e.click();return true})()`)
    b.clickText = (sel, text) => b.ev(`(()=>{const e=[...document.querySelectorAll(${JSON.stringify(sel)})].find(x=>x.textContent.includes(${JSON.stringify(text)}));if(!e)return false;e.scrollIntoView({block:'center'});e.click();return true})()`)
    b.type = (sel, val) => b.ev(`(()=>{const e=document.querySelector(${JSON.stringify(sel)});if(!e)return false;e.focus();const s=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;s.call(e,${JSON.stringify(String(val))});e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));return true})()`)
    b.text = () => b.ev('document.body.innerText')
    b.close = () => { try { ws.close() } catch { /* */ } proc.kill() }
    return b
}

/** Prüft Konsole und API-Antworten seit der letzten Navigation */
function clean(b, name) {
    const bad = b.logs.filter(l => !/favicon|sse|webhook|net::ERR|ResizeObserver|Failed to load resource/.test(l.txt))
    const i18n = bad.filter(l => /\[intlify\]|Not found '|vue-i18n/i.test(l.txt))
    check(i18n.length === 0, `${name}: keine i18n-Warnungen`, i18n.map(l => l.txt).slice(0, 3).join(' || '))
    const rest = bad.filter(l => !i18n.includes(l))
    check(rest.length === 0, `${name}: keine Konsolenfehler`, rest.map(l => l.type + ': ' + l.txt).slice(0, 3).join(' || '))
    const ap = b.apierr.filter(a => BAD_API.test(a.text || '') || BAD_API.test(a.msg || ''))
    check(ap.length === 0, `${name}: keine API-Fehler IMMO_INTERNAL/UNKNOWN/DB`, ap.map(a => a.fn + ' ' + a.text).slice(0, 3).join(' || '))
}



const S = {}
const run = async (name, fn) => { if (only && !only.includes(name)) return; console.log(`\n== ${name}`); try { await fn() } catch (e) { fail(`${name}: Ausnahme`, String(e.message || e).slice(0, 300)) } }
const tab = async (b, key) => { await b.click(`[value="x:${key}"], [value="f:${key}"], [value="a:${key}"]`) }
const tabByText = async (b, text) => b.ev(`(()=>{const e=[...document.querySelectorAll('.immo-detail__tabs .v-tab')].find(x=>x.textContent.trim()===${JSON.stringify(text)});if(!e)return false;e.scrollIntoView({block:'center'});e.click();return true})()`)

async function findOrCreate(entity, filter, values) {
    const l = await api.ok('entityList', { entity, filter, limit: 1 })
    if (l.rows?.length) return l.rows[0].key
    return (await api.ok('entitySave', { entity, values })).key
}

await run('seed', async () => {
    S.t = await seedTariff()
    S.unit = await findOrCreate('units_immo', [{ column: 'name', op: 'eq', value: 'U8 Wohnung 1' }], { name: 'U8 Wohnung 1', building_id: S.t.building_id, unit_type_code: 'apartment', valid_from: '2020-01-01' })
    S.plot = await findOrCreate('plots_immo', [{ column: 'name', op: 'eq', value: 'U8 Flurstück Musterweg' }], { name: 'U8 Flurstück Musterweg', street: 'Musterweg 8', city: 'Strausberg', valid_from: '2020-01-01' })
    const pt = (name, v) => findOrCreate('meter_points_immo', [{ column: 'name', op: 'eq', value: name }], { name, valid_from: '2020-01-01', measure_mode_code: 'cumulative', point_kind_code: 'physical', ...v })
    S.pt_unit = await pt('U8 Wärme Wohnung 1', { medium_code: 'heat', unit_code: 'kwh', unit_id: S.unit, meter_class_code: 'heat_energy' })
    S.pt_plot = await pt('U8 Gartenwasser', { medium_code: 'water_cold', unit_code: 'm3', plot_id: S.plot, meter_class_code: 'water_garden' })
    for (const [point, serial, type, unit] of [[S.pt_unit, 'U8-3001', 'heat_meter', 'kwh'], [S.pt_plot, 'U8-4001', 'water_cold_meter', 'm3']]) {
        const dev = await findOrCreate('meter_devices_immo', [{ column: 'serial_no', op: 'eq', value: serial }], { meter_point_id: point, serial_no: serial, valid_from: '2020-01-01', factor: 1, manufacturer: 'Muster', model: 'M-8', meter_type_code: type })
        const reg = await findOrCreate('meter_registers_immo', [{ column: 'device_id', op: 'eq', value: dev }, { column: 'register_type_code', op: 'eq', value: 'total' }], { device_id: dev, register_type_code: 'total', valid_from: '2020-01-01', is_primary: true, unit_code: unit })
        const have = (await api.ok('entityList', { entity: 'meter_readings_immo', filter: [{ column: 'register_id', op: 'eq', value: reg }], limit: 1 })).rows?.length
        if (!have) { const j = await api.call('saveReading', { register_id: reg, reading_date: '2026-11-01', value: 1234, reading_mode_code: 'manual' }); if (!j.success && j.text !== 'IMMO_DUPLICATE') throw new Error('saveReading ' + j.text) }
    }
    const u7 = await api.ok('entityList', { entity: 'buildings_immo', filter: [{ column: 'name', op: 'eq', value: 'U7 Haus Beispielweg 7' }], limit: 1 })
    S.u7 = u7.rows?.[0]?.key || null
    ok('Testdaten angelegt', JSON.stringify({ unit: S.unit, plot: S.plot, u7: S.u7 }))
})
S.t ??= await seedTariff()

const open = async (b, url) => { await b.goto(url); return b.waitFor('.immo-detail__tabs .v-tab', 20000) }
const eurRe = /\d[\d.]*,\d{2}\s*€/

await run('building', async () => {
    const b = await launch()
    check(await open(b, `/immobilien/haus/${S.t.building_id}`), 'Hausakte öffnet')
    const tabs = await b.ev(`[...document.querySelectorAll('.immo-detail__tabs .v-tab')].map(x=>x.textContent.trim())`)
    for (const want of ['Einheiten', 'Verträge', 'Zähler', 'Kosten', 'Abrechnungen', 'Lieferverträge', 'Ergebnis', 'Dokumente'])
        check(tabs.includes(want), `Reiter „${want}“ vorhanden`, tabs.join(' | '))
    await b.shot('building-tabs-1400')
    await tabByText(b, 'Verträge'); check(await b.waitFor('.contracts, .immo-contracts, [data-test="contracts-list"], .v-window-item--active table, .v-window-item--active .v-card', 15000), 'Reiter Verträge zeigt Inhalt')
    await sleep(1500); await b.shot('building-contracts-1400')
    check(!(await b.ev(`!!document.querySelector('.v-window-item--active .v-toolbar-title, .v-window-item--active header.page-header')`)), 'Verträge eingebettet ohne eigenen Seitenkopf')
    await tabByText(b, 'Zähler'); check(await b.waitFor('.v-window-item--active .mt, .v-window-item--active [class*="meter"]', 15000), 'Reiter Zähler zeigt den Zählerbaum')
    await sleep(1500); await b.shot('building-meters-1400')
    await tabByText(b, 'Kosten'); await sleep(1500); await b.shot('building-costs-1400')
    await tabByText(b, 'Abrechnungen'); check(await b.waitFor('[data-test="object-settlements"]', 15000), 'Reiter Abrechnungen lädt')
    await sleep(1500)
    const sdo = (await api.ok('getSettlementDeadlineOverview', { building_id: S.t.building_id })).rows || []
    check(await b.ev(`document.querySelectorAll('[data-test="object-settlement-row"]').length`) === sdo.length, `Reiter Abrechnungen zeigt ${sdo.length} Zeile(n) wie die Datenbank`)
    await b.shot('building-settlements-1400')
    await tabByText(b, 'Lieferverträge'); check(await b.waitFor('[data-test="object-tariff"] [data-contract]', 15000), 'Reiter Lieferverträge listet Verträge mit Ampel')
    check(await b.ev(`document.querySelector('[data-test="object-tariff"] [data-ampel="red"]')!==null`), 'Warnfall steht rot in der Liste')
    await b.shot('building-tariff-1400')
    await b.click('[data-test="object-tariff"] [data-contract]'); await sleep(1500)
    check(/liefervertrag\/\d+|supply-contract\/\d+/.test(await b.ev('location.pathname')), 'Klick führt zum Liefervertrag')
    await b.goto(`/immobilien/haus/${S.t.building_id}`); await b.waitFor('.immo-detail__tabs .v-tab', 20000)
    await tabByText(b, 'Ergebnis'); check(await b.waitFor('[data-test="object-result"]', 15000), 'Reiter Ergebnis lädt')
    await sleep(2500)
    const res = await b.ev(`document.querySelector('[data-test="object-result"]').innerText`)
    check(/Einnahmen|Wählen Sie oben/.test(res), 'Ergebnis zeigt Zahlen oder bittet um Eigentümer', res.slice(0, 80))
    await b.shot('building-result-1400')
    await tabByText(b, 'Dokumente'); check(await b.waitFor('[data-test="att-upload"]', 15000), 'Reiter Dokumente bietet Hochladen direkt am Objekt')
    await b.shot('building-docs-1400')
    // Upload wirklich ausführen: kleine PDF-Datei, danach hängt das Dokument am Haus
    const stamp = Date.now()
    const pdf = path.join(os.tmpdir(), `u8-upload-${stamp}.pdf`)
    fs.writeFileSync(pdf, `%PDF-1.1\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 100]>>endobj\ntrailer<</Root 1 0 R>>\n%U8 ${stamp}\n%%EOF\n`)
    const before = (await api.ok('immoDocumentsList', { entity_type: 'building', entity_id: S.t.building_id })).documents.length
    await b.click('[data-test="att-upload"]'); await b.waitFor('.v-dialog input[type=file]', 8000)
    const doc = await b.send('DOM.getDocument', { depth: 0 })
    const inp = await b.send('DOM.querySelector', { nodeId: doc.result.root.nodeId, selector: '.v-dialog input[type=file]' })
    await b.send('DOM.setFileInputFiles', { nodeId: inp.result.nodeId, files: [pdf] }); await sleep(800)
    await b.shot('building-upload-1400')
    check(await b.clickText('.v-dialog .v-btn', 'Hochladen'), 'Upload: „Hochladen“ geklickt')
    let after = before
    for (let i = 0; i < 30 && after === before; i++) { await sleep(500); after = (await api.ok('immoDocumentsList', { entity_type: 'building', entity_id: S.t.building_id })).documents.length }
    check(after === before + 1, 'Upload: Dokument hängt danach am Haus', `${before} -> ${after}`)
    await sleep(1500)
    check(await b.ev(`document.querySelectorAll('.v-window-item--active .v-list-item, .v-window-item--active li, .v-window-item--active tbody tr').length`) >= after, 'Upload: Liste im Reiter zeigt das Dokument')
    fs.rmSync(pdf, { force: true })
    S.uploaded = true
    clean(b, 'Hausakte')
    b.close()
})

await run('scope', async () => {
    if (!S.u7) return
    const all = (await api.ok('entityList', { entity: 'contracts_immo', limit: 1 })).total
    const b = await launch()
    check(await open(b, `/immobilien/haus/${S.u7}`), 'Haus mit Verträgen öffnet')
    await tabByText(b, 'Verträge'); await sleep(3500)
    const n = await b.ev(`(()=>{const t=(document.querySelector('.v-window-item--active')?.innerText||'').split('\\n').map(x=>x.trim());const i=t.indexOf('Verträge');return i>=0?t[i+1]:null})()`)
    check(n && Number(n) > 0 && Number(n) < Number(all), 'Verträge des Hauses sind auf das Haus begrenzt', `Haus ${n} von ${all}`)
    await b.shot('building-u7-contracts-1400')
    clean(b, 'Haus mit Verträgen')
    b.close()
})

await run('unit', async () => {
    const b = await launch()
    check(await open(b, `/immobilien/einheit/${S.unit}`), 'Einheitenakte öffnet')
    await tabByText(b, 'Zähler'); check(await b.waitFor('[data-test="object-meter-row"]', 15000), 'Einheit zeigt ihren Zähler mit letzter Ablesung')
    const t = await b.ev(`document.querySelector('[data-test="object-meters"]').innerText`)
    check(/1\.234/.test(t) && /01\.11\.2026|1\.11\.2026/.test(t), 'Letzte Ablesung steht dabei', t.slice(0, 100))
    await b.shot('unit-meters-1400')
    await tabByText(b, 'Lieferverträge'); check(await b.waitFor('[data-test="object-tariff"]', 15000), 'Einheit: Reiter Lieferverträge lädt')
    await sleep(1500); check(await b.ev(`!!document.querySelector('[data-test="object-tariff-empty"], [data-test="object-tariff"] [data-contract]')`), 'Einheit: Lieferverträge zeigen Inhalt oder Leerzustand')
    await tabByText(b, 'Verträge'); await sleep(2000); await b.shot('unit-contracts-1400')
    await tabByText(b, 'Dokumente'); check(await b.waitFor('[data-test="att-upload"]', 15000), 'Einheit: Dokumente mit Hochladen')
    clean(b, 'Einheitenakte')
    b.close()
})

await run('plot', async () => {
    const b = await launch()
    check(await open(b, `/immobilien/grundstueck/${S.plot}`), 'Grundstücksakte öffnet')
    await tabByText(b, 'Zähler'); check(await b.waitFor('[data-test="object-meter-row"]', 15000), 'Grundstück zeigt seinen Zähler')
    await b.shot('plot-meters-1400')
    await tabByText(b, 'Lieferverträge'); check(await b.waitFor('[data-test="object-tariff"]', 15000), 'Grundstück: Reiter Lieferverträge lädt')
    await sleep(1500); check(await b.ev(`!!document.querySelector('[data-test="object-tariff-empty"], [data-test="object-tariff"] [data-contract]')`), 'Grundstück: Lieferverträge zeigen Inhalt oder Leerzustand')
    clean(b, 'Grundstücksakte')
    b.close()
})

await run('owner', async () => {
    const b = await launch()
    check(await open(b, `/immobilien/eigentuemer/${S.t.owner_id}`), 'Eigentümerakte öffnet')
    await tabByText(b, 'Lieferverträge'); check(await b.waitFor('[data-test="object-tariff"] [data-contract]', 15000), 'Eigentümer: Lieferverträge mit Ampel')
    await tabByText(b, 'Ergebnis'); check(await b.waitFor('[data-test="result-kpis"]', 15000), 'Eigentümer: Ergebnis mit Kennzahlen')
    await b.shot('owner-result-1400')
    await tabByText(b, 'Verträge'); await sleep(2000); await b.shot('owner-contracts-1400')
    clean(b, 'Eigentümerakte')
    b.close()
})

await run('mobile', async () => {
    const b = await launch({ W: 390, H: 844, mobile: true })
    await open(b, `/immobilien/haus/${S.t.building_id}`)
    for (const [name, label] of [['contracts', 'Verträge'], ['tariff', 'Lieferverträge'], ['result', 'Ergebnis'], ['settlements', 'Abrechnungen']]) {
        await tabByText(b, label); await sleep(2000)
        const w = await b.ev(`document.documentElement.scrollWidth - document.documentElement.clientWidth`)
        check(w <= 1, `390 px: ${name} ohne seitliches Überlaufen`, String(w))
        await b.shot(`building-${name}-390`)
    }
    clean(b, 'mobil')
    b.close()
})

// Aufräumen: hochgeladene Testdokumente am Haus wieder entfernen
let removed = 0
for (const d of (await api.ok('immoDocumentsList', { entity_type: 'building', entity_id: S.t.building_id })).documents || []) { const j = await api.call('entityDelete', { entity: 'documents_immo', id: d.id ?? d.document_id }); if (j.success) removed++; else console.log('  Aufräumen Dokument: ' + j.text) }
console.log(`  Aufgeräumt: ${removed} Testdokumente entfernt`)
console.log(`\n${checks} Prüfungen, ${failures} Fehler`)
if (failures) console.log('Fehlgeschlagen: ' + report.join('; '))
process.exit(failures ? 1 : 0)
