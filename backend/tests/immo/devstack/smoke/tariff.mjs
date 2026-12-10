// Rauchtest und Durchlauf des Bereichs Tarifcheck (Kürzel u8): Übersicht mit Ampel, Liefervertrag mit Ergebnis, Preise, Vergleich, Wechsel, Startseite.
// Voraussetzung: devstack.sh start --vite       Aufruf: node backend/tests/immo/devstack/smoke/tariff.mjs [--only=a,b] [--shots=<verzeichnis>]
// Abschnitte: seed api overview detail compare newprice switch create dashboard missing mobile rights en
// Prüft je Abschnitt: Konsolenfehler, vue-i18n-Warnungen, Vue-Warnungen und API-Antworten mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB.
// Testdaten tragen die Kennung "U8" (neutral, Musterweg 8); Wegwerfverträge der Abschnitte werden am Ende auf "storniert" gesetzt, damit Wiederholungen grün bleiben. Bildschirmfotos bei 1400 und 390 Pixel.
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { makeApi } from './meters-fixture.mjs'
import { seedTariff } from './tariff-fixture.mjs'

const here = path.dirname(fileURLToPath(import.meta.url))
const root = path.resolve(here, '../../../../..')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'ui', 'tariff')
const profBase = path.join(SCRATCH, 'u8', 'profile')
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
const today = new Date().toISOString().slice(0, 10)
const run = async (name, fn) => { if (only && !only.includes(name)) return; console.log(`\n== ${name}`); try { await fn() } catch (e) { fail(`${name}: Ausnahme`, String(e.message || e).slice(0, 300)) } }
const sel = (t) => `[data-test="${t}"] input, input[data-test="${t}"], [data-test="${t}"] textarea`
const eur = (n) => new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(n)
const openSelect = (b, label) => b.ev(`(()=>{const f=[...document.querySelectorAll('.v-dialog .v-input')].find(e=>(e.querySelector('.v-label')?.textContent||'').trim().replace(/\\s*\\*$/,'').startsWith(${JSON.stringify(label)}));const t=f?.querySelector('.v-field');if(!t)return false;t.scrollIntoView({block:'center'});f.querySelector('input')?.focus();t.dispatchEvent(new MouseEvent('mousedown',{bubbles:true,cancelable:true}));return true})()`)
const clickItem = async (b, text) => { await b.waitFor('.v-overlay-container .v-list-item', 4000); const r = await b.clickText('.v-overlay-container .v-list-item', text); if (!r) console.log('  Einträge: ' + JSON.stringify(await b.ev(`[...document.querySelectorAll('.v-overlay-container .v-list-item')].map(x=>x.textContent.trim()).slice(0,12)`))); return r }

/** Wegwerfvertrag mit eigener Messstelle (am Grundstück, damit kein Ablese-Rundgang entsteht); alle Wegwerfverträge werden am Ende storniert */
const throwaways = []
const throwPlot = async () => { const l = await api.ok('entityList', { entity: 'plots_immo', filter: [{ column: 'name', op: 'eq', value: 'U8 Flurstück Musterweg' }], limit: 1 }); return l.rows?.[0]?.key ?? (await api.ok('entitySave', { entity: 'plots_immo', values: { name: 'U8 Flurstück Musterweg', street: 'Musterweg 8', city: 'Strausberg', valid_from: '2020-01-01' } })).key }
async function throwaway(extra = {}) {
    const pt = (await api.ok('entitySave', { entity: 'meter_points_immo', values: { name: 'U8 Wechsel-Testzähler ' + Date.now() + '-' + throwaways.length, medium_code: 'electricity', unit_code: 'kwh', meter_class_code: 'electricity_main', measure_mode_code: 'cumulative', point_kind_code: 'physical', valid_from: '2020-01-01', plot_id: await throwPlot() } })).key
    const r = await api.ok('saveSupplyContract', {
        owner_id: S.seed.owner_id, title: 'U8 Wegwerf ' + Date.now(), medium_code: 'electricity', valid_from: '2025-01-01', supplier_party_id: S.seed.suppliers.special, tariff_name: 'Wegwerf', tariff_type_code: 'special_contract',
        supply_zipcode: '15344', expected_quantity: 3000, expected_unit_code: 'kwh', points: [{ meter_point_id: pt, valid_from: '2025-01-01' }],
        prices: [{ price_kind_code: 'work_price', amount: 45, currency: 'ct', unit_code: 'kwh', is_gross: true, valid_from: '2025-01-01' }, { price_kind_code: 'base_price', amount: 12, currency: 'EUR', per_interval_code: 'monthly', is_gross: true, valid_from: '2025-01-01' }], ...extra,
    })
    throwaways.push(r.contract_id)
    return r.contract_id
}
async function cleanup() {
    // Wegwerfverträge am Ende entfernen (Entwurf setzen, dann löschen), damit die Dev-DB mit jedem Lauf nicht wächst; auch Altlasten früherer Läufe
    const all = new Set(throwaways)
    for (const c of (await api.ok('getSupplyContracts', { include_ended: true })).contracts || []) if (/^U8 (Wegwerf|UI-Test|Angebot)/.test(c.title || c.tariff_name || '')) all.add(c.contract_id)
    for (const id of all) {
        for (const col of ['from_contract_id', 'to_contract_id']) for (const sw of (await api.ok('entityList', { entity: 'supplier_switches_immo', filter: [{ column: col, op: 'eq', value: id }], limit: 50 })).rows || []) await api.call('entityDelete', { entity: 'supplier_switches_immo', id: sw.key })
    }
    for (const id of all) {
        await api.call('saveSupplyContract', { contract_id: id, status_code: 'draft' })
        const j = await api.call('entityDelete', { entity: 'contracts_immo', id })
        if (!j.success) console.log('  Aufräumen: ' + id + ' ' + j.text)
    }
    for (const p of (await api.ok('entityList', { entity: 'meter_points_immo', filter: [{ column: 'name', op: 'starts', value: 'U8 Wechsel-Testzähler' }], limit: 200 })).rows || []) await api.call('entityDelete', { entity: 'meter_points_immo', id: p.key })
    console.log(`  Aufgeräumt: ${all.size} Wegwerfverträge entfernt`)
}

await run('seed', async () => {
    S.seed = await seedTariff()
    ok('Testdaten angelegt', JSON.stringify(S.seed).slice(0, 140))
})
S.seed ??= await seedTariff()
const C = S.seed.contracts

await run('api', async () => {
    const ov = await api.ok('getTariffOverview', {})
    const by = Object.fromEntries(ov.contracts.map(c => [c.contract_id, c]))
    check(by[C.basic]?.ampel === 'red', 'Übersicht: Grundversorgung zu teuer ist rot', by[C.basic]?.ampel)
    check((by[C.basic]?.flags || []).includes('basic_supply') && (by[C.basic]?.flags || []).includes('expensive'), 'Übersicht: Kennungen basic_supply und expensive', JSON.stringify(by[C.basic]?.flags))
    check(by[C.ok]?.ampel === 'green', 'Übersicht: unauffälliger Gasvertrag ist grün', by[C.ok]?.ampel)
    check(by[C.empty]?.ampel === 'grey', 'Übersicht: Vertrag ohne Angaben ist grau', by[C.empty]?.ampel)
    const gc = await api.ok('getSupplyContract', { contract_id: C.basic })
    check(gc.prices.length >= 2 && gc.contract.supplier_name?.includes('U8'), 'getSupplyContract liefert Preisstände und Lieferant')
    const ck = await api.ok('checkTariff', { contract_id: C.basic, persist: false })
    const ready = (ck.portals || []).filter(p => p.status === 'ready')
    check(ready.length > 0, 'checkTariff liefert mindestens einen bereiten Portal-Link', String(ready.length))
    check(ready.every(p => /^https:\/\/[^?]+\?[^#]*$/.test(p.url) && !/U8|Grundversorger|Musterweg/i.test(p.url)), 'Portal-Links enthalten keine Namen oder Adressen', ready.map(p => p.url).join(' ').slice(0, 200))
    check(ready.some(p => p.url.includes('15344') && p.url.includes('3500')), 'Portal-Link trägt Postleitzahl und Verbrauch', ready[0]?.url)
    const nf = await api.call('getSupplyContract', { contract_id: 99999999 })
    check(!nf.success && nf.text === 'IMMO_NOT_FOUND', 'Unbekannter Vertrag liefert IMMO_NOT_FOUND', nf.text)
    const bad = await api.call('saveSupplyPrice', { contract_id: C.ok, price_kind_code: 'work_price', amount: -1, valid_from: '2026-01-01' })
    check(!bad.success && !BAD_API.test(bad.text || ''), 'Negativer Preis liefert sauberen Fehler', bad.text)
})

await run('overview', async () => {
    const b = await launch()
    await b.goto('/immobilien/tarifcheck')
    check(await b.waitFor(`[data-contract="${C.basic}"]`, 15000), 'Übersicht zeigt den Grundversorgungsvertrag')
    const t = await b.text()
    check(await b.ev(`document.querySelector('[data-contract="${C.basic}"]').dataset.ampel`) === 'red', 'Grundversorgung zu teuer ist rot')
    check(await b.ev(`document.querySelector('[data-contract="${C.ok}"]').dataset.ampel`) === 'green', 'Unauffälliger Vertrag ist grün')
    check(t.includes(T('immo.tariff.mark.basic_supply')) && t.includes(T('immo.tariff.mark.expensive')), 'Marker Grundversorgung und Preis über Referenz sichtbar')
    check(t.includes('U8 Grundversorger Beispiel') && t.includes('U8 Haus Musterweg 8'), 'Anbieter und Haus stehen in der Zeile')
    check(/\d+ mit Handlungsbedarf/.test(t), 'Zusammenfassung nennt die roten Verträge')
    check(t.includes('3.500 kWh') && t.includes('1.885,50'), 'Jahresverbrauch und Jahreskosten sichtbar', '')
    const wp = await b.ev(`document.querySelector('[data-contract="${C.basic}"] [data-test="work-price"]')?.innerText || ''`)
    const bp = await b.ev(`document.querySelector('[data-contract="${C.basic}"] [data-test="base-price"]')?.innerText || ''`)
    check(wp.includes('48,9 ct') && bp.includes('14,50'), 'Übersicht nennt Arbeitspreis und Grundpreis', wp + ' | ' + bp)
    await b.shot('overview-1400')
    await b.click('[data-test="only-warnings"] input')
    await sleep(500)
    check(!(await b.ev(`!!document.querySelector('[data-contract="${C.ok}"]')`)) && (await b.ev(`!!document.querySelector('[data-contract="${C.basic}"]')`)), '„Nur Warnungen“ blendet den grünen Vertrag aus')
    clean(b, 'Übersicht')
    b.close()
})

await run('detail', async () => {
    const b = await launch()
    await b.goto(`/immobilien/liefervertrag/${C.basic}`)
    check(await b.waitFor('[data-test="check-verdict"]', 15000), 'Vertrag zeigt das Ergebnis des Tarifchecks')
    check(await b.ev(`document.querySelector('[data-test="check-verdict"]').dataset.verdict`) === 'basic_supply', 'Urteil ist Grundversorgung')
    const t = await b.text()
    check(t.includes(T('immo.tariff.check.legal_title')) && /Frist von 14 Tagen/.test(t) && t.includes('§ 20'), 'Rechtslage nennt Frist und Rechtsgrundlage aus der Datenbank')
    check(await b.ev(`!!document.querySelector('[data-flag="expensive"]')`) && /33,3 %/.test(t), 'Warnung „zu teuer“ mit Prozent steht als Satz da')
    check(await b.ev(`!!document.querySelector('[data-test="notice-text"]')`), 'Kündigungsfenster ist beschrieben')
    await b.shot('detail-1400')
    await b.click('[data-tab="prices"]'); await sleep(700)
    check(await b.ev(`document.querySelectorAll('[data-test="price-table"] tbody tr').length`) >= 2, 'Reiter Preise zeigt die Preisstände')
    check((await b.text()).includes('48,9 ct'), 'Arbeitspreis in Cent je kWh', '')
    await b.shot('prices-1400')
    await b.click('[data-tab="usage"]'); await b.waitFor('.mc__table', 20000)
    check(await b.ev(`!!document.querySelector('.mc__table')`), 'Reiter Verbrauch zeigt die Verbrauchstabelle')
    await b.shot('usage-1400')
    await b.click('[data-tab="docs"]'); await b.waitFor('[data-test="att-upload"]', 20000)
    check(await b.ev(`!!document.querySelector('[data-test="att-upload"]')`), 'Reiter Belege bietet Hochladen an')
    await b.shot('docs-1400')
    clean(b, 'Vertrag')
    b.close()
})

await run('compare', async () => {
    const b = await launch()
    await b.goto(`/immobilien/liefervertrag/${C.basic}?tab=compare`)
    check(await b.waitFor('a[data-portal]', 15000), 'Vergleichsportal-Links erscheinen')
    const hrefs = await b.ev(`[...document.querySelectorAll('a[data-portal]')].map(a=>({h:a.href,t:a.target,r:a.rel}))`)
    check(hrefs.every(a => a.t === '_blank' && /noopener/.test(a.r)), 'Portal-Links öffnen im neuen Tab mit noopener', JSON.stringify(hrefs[0]))
    check(hrefs.some(a => a.h.startsWith('https://strom.check24.de/vergleich?product=power&zipcode=15344&consumption=3500')), 'Portal-Link ist mit Postleitzahl und Verbrauch vorbelegt', hrefs[0]?.h)
    const priv = await b.ev(`document.querySelector('[data-test="privacy-note"]')?.innerText || ''`)
    check(/15344/.test(priv) && /3\.500/.test(priv) && /Keine Namen/.test(priv), 'Hinweis nennt, dass nur PLZ und Verbrauch das System verlassen', priv.slice(0, 120))
    await b.type(sel('offer-name'), 'U8 Angebot Test')
    await b.type(sel('offer-work'), '30')
    await b.type(sel('offer-base'), '12')
    await b.click('[data-test="offer-compare"]')
    check(await b.waitFor('[data-test="offer-result"]', 8000), 'Angebotsvergleich liefert ein Ergebnis')
    check(await b.ev(`document.querySelector('[data-test="offer-result"]').dataset.recommendation`) === 'switch', 'Empfehlung: Wechseln lohnt sich')
    const exp = await api.ok('compareTariff', { contract_id: C.basic, offer: { prices: [{ price_kind_code: 'work_price', amount: 30, currency: 'ct', unit_code: 'kwh', is_gross: true }, { price_kind_code: 'base_price', amount: 12, currency: 'EUR', per_interval_code: 'monthly', is_gross: true }] } })
    const rt = await b.ev(`document.querySelector('[data-test="offer-result"]').innerText`)
    check(rt.replace(/\s/g, ' ').includes(eur(exp.saving_year).replace(/\s/g, ' ')), 'Ersparnis im Bildschirm stimmt mit der Datenbank überein', eur(exp.saving_year))
    await b.shot('compare-1400')
    // zu bald wechseln ohne Sonderkündigung: Fehler wird verständlich gezeigt, nichts wird gespeichert
    clean(b, 'Vergleich')
    b.close()
})

await run('newprice', async () => {
    const id = await throwaway()
    const b = await launch()
    await b.goto(`/immobilien/liefervertrag/${id}?tab=prices`)
    check(await b.waitFor('[data-test="new-price"]', 15000), 'Knopf „Preisstand hinzufügen“ vorhanden')
    const before = (await api.ok('getSupplyContract', { contract_id: id })).prices.length
    await b.click('[data-test="new-price"]')
    check(await b.waitFor(sel('price-amount'), 5000), 'Preisdialog öffnet')
    await b.type(sel('price-amount'), '47,5')
    await b.shot('price-dialog-1400')
    await b.click('[data-test="price-save"]')
    await sleep(2500)
    const after = await api.ok('getSupplyContract', { contract_id: id })
    check(after.prices.length === before + 1, 'Neuer Preisstand ist gespeichert', `${before} -> ${after.prices.length}`)
    check(after.prices.filter(p => p.price_kind_code === 'work_price').some(p => p.valid_to), 'Der frühere Arbeitspreis endet am Tag davor (Verlauf bleibt)')
    check((await b.text()).includes('47,5 ct'), 'Neuer Preis steht in der Tabelle')
    // Fehlermeldung am Feld: Betrag leer
    await b.click('[data-test="new-price"]'); await sleep(600)
    await b.click('[data-test="price-save"]'); await sleep(600)
    check((await b.text()).includes(T('immo.error.IMMO_REQUIRED')), 'Leerer Betrag wird am Feld gemeldet')
    clean(b, 'Preisstand')
    b.close()
})

await run('switch', async () => {
    const id = await throwaway()
    const b = await launch()
    await b.goto(`/immobilien/liefervertrag/${id}?tab=compare`)
    await b.waitFor(sel('offer-work'), 15000)
    await b.type(sel('offer-name'), 'U8 Angebot Wechsel')
    await b.type(sel('offer-work'), '25')
    await b.type(sel('offer-base'), '10')
    await b.click('[data-test="offer-compare"]')
    check(await b.waitFor('[data-test="offer-result"]', 8000), 'Vergleich für den Wechsel gerechnet')
    await b.click('[data-test="switch-open"]')
    check(await b.waitFor(sel('switch-date'), 5000), 'Dialog „Wechsel vermerken“ öffnet')
    await b.shot('switch-dialog-1400')
    await b.click('[data-test="switch-save"]')
    let url = ''
    for (let i = 0; i < 20; i++) { await sleep(500); url = await b.ev('location.pathname'); if (!url.endsWith('/' + id)) break }
    const m = url.match(/(\d+)$/)
    check(m && Number(m[1]) !== id, 'Nach dem Vermerken öffnet der neue Vertrag', url)
    if (m) {
        throwaways.push(Number(m[1]))
        const old = (await api.ok('getSupplyContract', { contract_id: id })).contract
        check(old.valid_to && ['ended', 'terminated'].includes(old.status_code), 'Alter Vertrag endet', `${old.status_code} ${old.valid_to}`)
        const nw = await api.ok('getSupplyContract', { contract_id: Number(m[1]) })
        check(nw.prices.some(p => p.price_kind_code === 'work_price' && Number(p.amount) === 25), 'Neuer Vertrag trägt die Preise des Angebots')
        check(nw.switches.length >= 1, 'Wechsel ist in der Wechselhistorie protokolliert')
    }
    await b.shot('switched-1400')
    clean(b, 'Wechsel')
    b.close()
})

await run('create', async () => {
    const b = await launch()
    await b.goto('/immobilien/tarifcheck')
    await b.waitFor('[data-test="new-contract"]', 15000)
    await b.click('[data-test="new-contract"]')
    check(await b.waitFor('[data-test="form-save"]', 5000), 'Dialog „Vertrag anlegen“ öffnet')
    await b.click('[data-test="form-save"]'); await sleep(600)
    check((await b.text()).includes(T('immo.error.IMMO_REQUIRED')), 'Pflichtfelder werden am Feld gemeldet')
    await openSelect(b, T('immo.tariff.form.medium'))
    check(await clickItem(b, 'Strom'), 'Art „Strom“ wählbar')
    await openSelect(b, T('immo.tariff.form.owner'))
    await sleep(800)
    // gezielt suchen statt auf die Position in der Liste zu vertrauen (bei vielen Eigentümern stehen nur die ersten Einträge im Menü)
    await b.ev(`(()=>{const i=document.activeElement; if(i&&i.tagName==='INPUT'){Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'U8 Eigentümer'); i.dispatchEvent(new Event('input',{bubbles:true}))}})()`)
    await sleep(1200)
    check(await clickItem(b, 'U8 Eigentümer'), 'Eigentümer wählbar')
    await b.type(sel('form-work-price'), '39,9')
    await b.type(sel('form-base-price'), '9,5')
    await b.shot('create-dialog-1400')
    // Einheit des Arbeitspreises wählen (Auswahl „Einheit“)
    await openSelect(b, T('immo.tariff.form.work_unit'))
    check(await clickItem(b, 'Kilowattstunde'), 'Einheit wählbar')
    await b.click('[data-test="form-save"]')
    let url = ''
    for (let i = 0; i < 20; i++) { await sleep(500); url = await b.ev('location.pathname'); if (/liefervertrag\/\d+/.test(url) || /supply-contract\/\d+/.test(url)) break }
    const m = url.match(/(\d+)$/)
    check(!!m, 'Nach dem Anlegen öffnet der neue Vertrag', url)
    if (m) {
        throwaways.push(Number(m[1]))
        const c = await api.ok('getSupplyContract', { contract_id: Number(m[1]) })
        check(c.prices.length === 2 && c.prices.some(p => p.price_kind_code === 'work_price' && p.currency === 'ct' && Number(p.amount) === 39.9), 'Preise stehen richtig in der Datenbank (39,9 ct und Grundpreis)')
        await api.call('saveSupplyContract', { contract_id: Number(m[1]), title: 'U8 UI-Test ' + Date.now() })
        await b.shot('created-1400')
    }
    clean(b, 'Anlegen')
    b.close()
})

await run('dashboard', async () => {
    const b = await launch()
    await b.goto('/immobilien')
    check(await b.waitFor('[data-immo-card="tariff"]', 45000), 'Startseite hat die Tarif-Karte')
    for (let i = 0; i < 40 && !(await b.ev(`!!document.querySelector('[data-immo-card="tariff"] a[href*="liefervertrag"], [data-immo-card="tariff"] a[href*="supply-contract"]')`)); i++) await sleep(500)
    const card = await b.ev(`(()=>{const c=document.querySelector('[data-immo-card="tariff"]');return {cls:c.className,text:c.innerText,links:[...c.querySelectorAll('a')].map(a=>a.getAttribute('href'))}})()`)
    check(/--l3/.test(card.cls), 'Karte ist rot (Stufe 3) bei Warnfall', card.cls.slice(0, 80))
    check(/mit Handlungsbedarf/.test(card.text), 'Karte nennt die Zahl der roten Verträge')
    check(card.links.some(h => /liefervertrag\/\d+/.test(h || '')), 'Zeilen führen zum Liefervertrag', card.links.join(' '))
    check(card.links.some(h => /tarifcheck$/.test(h || '')), 'Knopf führt zur Tarifübersicht', card.links.join(' '))
    check(card.text.includes('U8 Grundversorger Beispiel') && /spart/.test(card.text), 'Karte nennt Anbieter und Ersparnis')
    await b.ev(`document.querySelector('[data-immo-card="tariff"]').scrollIntoView({block:'center'})`)
    await b.shot('dashboard-1400')
    clean(b, 'Startseite')
    b.close()
})

await run('missing', async () => {
    const b = await launch()
    await b.send('Fetch.enable', { patterns: [{ urlPattern: '*/api/immo/*', requestStage: 'Request' }] })
    b.ws.addEventListener('message', m => {
        const d = JSON.parse(m.data)
        if (d.method !== 'Fetch.requestPaused') return
        const post = d.params.request.postData || ''
        if (/getTariffOverview|checkTariff|getSupplyContract/.test(post)) {
            const fnm = (post.match(/getTariffOverview|checkTariff|getSupplyContract/) || [''])[0]
            b.send('Fetch.fulfillRequest', { requestId: d.params.requestId, responseCode: 200, responseHeaders: [{ name: 'content-type', value: 'application/json' }], body: Buffer.from(JSON.stringify({ success: false, text: 'IMMO_FUNCTION_UNKNOWN', payload: { message: 'Unbekannte Funktion', params: { function: fnm } } })).toString('base64') })
        } else b.send('Fetch.continueRequest', { requestId: d.params.requestId })
    })
    await b.goto('/immobilien/tarifcheck')
    await sleep(1500)
    check((await b.text()).includes(T('immo.tariff.missing')), 'Übersicht erklärt freundlich, wenn die Funktion fehlt')
    await b.goto(`/immobilien/liefervertrag/${C.basic}`)
    await sleep(1500)
    check((await b.text()).includes(T('immo.tariff.missing')), 'Vertrag erklärt freundlich, wenn die Funktion fehlt')
    await b.goto('/immobilien')
    check(await b.waitFor('[data-immo-card="tariff"]', 45000), 'Startseite lädt trotzdem')
    await sleep(4000)
    check((await b.ev(`document.querySelector('[data-immo-card="tariff"]').innerText`)).includes('Fachpaket'), 'Tarif-Karte zeigt „wird verfügbar“')
    const exc = b.logs.filter(l => l.type === 'exception')
    check(exc.length === 0, 'Keine Ausnahmen im Browser', exc.map(l => l.txt).slice(0, 2).join(' || '))
    b.close()
})

await run('mobile', async () => {
    const b = await launch({ W: 390, H: 844, mobile: true })
    for (const [n, u, w] of [['overview', '/immobilien/tarifcheck', `[data-contract="${C.basic}"]`], ['detail', `/immobilien/liefervertrag/${C.basic}`, '[data-test="check-verdict"]'], ['prices', `/immobilien/liefervertrag/${C.basic}?tab=prices`, '[data-test="price-table"]'],
        ['compare', `/immobilien/liefervertrag/${C.basic}?tab=compare`, 'a[data-portal]'], ['usage', `/immobilien/liefervertrag/${C.basic}?tab=usage`, '.mc__table'], ['empty', `/immobilien/liefervertrag/${C.empty}`, '[data-test="missing-hint"]']]) {
        await b.goto(u); await b.waitFor(w, 15000); await sleep(1200); await b.shot(`${n}-390`)
        check(!(await b.ev('document.documentElement.scrollWidth > window.innerWidth + 2')), `390 px: ${n} ohne seitliches Überlaufen`)
    }
    await b.goto(`/immobilien/liefervertrag/${C.basic}?tab=compare`); await b.waitFor('a[data-portal]', 15000)
    const small = await b.ev(`[...document.querySelectorAll('.tf .v-btn, .tf a[data-portal]')].filter(e=>{const r=e.getBoundingClientRect();return r.width>0&&(r.height<44)}).map(e=>(e.textContent||'').trim().slice(0,30)+' '+Math.round(e.getBoundingClientRect().height))`)
    check(small.length === 0, '390 px: Knöpfe im Tarifcheck mindestens 44 px hoch', small.join(' | '))
    clean(b, 'mobil')
    b.close()
})

await run('rights', async () => {
    const b = await launch()
    await b.goto('/immobilien/tarifcheck')
    await b.waitFor('[data-test="new-contract"]', 15000)
    await b.ev(`(()=>{const s=document.querySelector('#app').__vue_app__.config.globalProperties.$pinia._s.get('immoStore');s.boot.permissions.actions=s.boot.permissions.actions.filter(a=>/\\.(read|view)$/.test(a))})()`)
    await sleep(800)
    check(!(await b.ev(`!!document.querySelector('[data-test="new-contract"]')`)), 'Ohne Schreibrecht fehlt „Vertrag anlegen“')
    b.close()
})

await run('en', async () => {
    const b = await launch()
    await b.goto('/immobilien/tarifcheck')
    await b.waitFor(`[data-contract="${C.basic}"]`, 15000)
    await b.ev(`document.querySelector('#app').__vue_app__.config.globalProperties.$i18n.locale='en'`)
    await sleep(1200)
    const t = await b.text()
    const de = ['Jahresverbrauch', 'Mögliche Ersparnis', 'Vertrag anlegen', 'Nur Warnungen', 'Nächster Kündigungstermin']
    const left = de.filter(x => t.includes(x))
    check(left.length === 0, 'Sprache en: keine deutschen Bezeichnungen der Übersicht', left.join(', '))
    check(/Annual consumption/.test(t), 'Sprache en: englische Beschriftungen sichtbar')
    await b.shot('overview-en-1400')
    clean(b, 'Sprache en')
    b.close()
})

await cleanup()
console.log(`\n${checks} Prüfungen, ${failures} Fehler`)
if (failures) console.log('Fehlgeschlagen: ' + report.join('; '))
process.exit(failures ? 1 : 0)
