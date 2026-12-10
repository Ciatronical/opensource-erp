// Sichtprüfung der gesamten Oberfläche mit einem echten Bestand (Wegwerf-Datenbank, Mandant der Auth-Kopie zeigt darauf).
// Liest KEINE festen Namen oder Kennungen: alles wird zur Laufzeit über die API geholt, damit das Skript frei von Echtdaten bleibt.
// Aufruf: node backend/tests/immo/devstack/smoke/realview.mjs [--only=teil,teil] [--width=1400|390] [--shots=<verzeichnis>]
// Je Seite und Breite: Bildschirmfoto (ganze Seite), Konsolenfehler, i18n-Warnungen, API-Fehler, verdächtige Texte
// (undefined, null, NaN, Invalid Date, rohe Schlüssel/Codes), seitliches Überlaufen bei schmaler Breite. Textauszüge landen neben den Fotos.
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { makeApi } from './meters-fixture.mjs'

const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'ui', 'real')
const profBase = path.join(SCRATCH, 'ui', 'profile-real')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const sleep = ms => new Promise(r => setTimeout(r, ms))
const api = makeApi()
const BAD_API = /IMMO_INTERNAL|IMMO_FUNCTION_UNKNOWN|IMMO_DB/
const SUSPECT = /\bundefined\b|\bnull\b|\bNaN\b|Invalid Date|\[object|\bimmo\.[a-z_0-9]+\.[a-z_0-9.]+|\b[a-z]{3,}_[a-z_0-9]{3,}\b/g
let problems = 0

async function launch({ W, H, mobile }) {
    const port = 9400 + Math.floor(Math.random() * 500)
    const prof = path.join(profBase, String(port))
    fs.mkdirSync(prof, { recursive: true })
    const proc = spawn(CHROME, ['--headless=new', '--no-sandbox', '--disable-gpu', `--remote-debugging-port=${port}`, `--window-size=${W},${H}`, `--user-data-dir=${prof}`, 'about:blank'], { stdio: 'ignore' })
    let targets
    for (let i = 0; i < 60; i++) { try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); break } catch { await sleep(200) } }
    const ws = new WebSocket(targets.find(t => t.type === 'page').webSocketDebuggerUrl)
    await new Promise(r => (ws.onopen = r))
    let id = 0; const pend = {}; const reqs = {}
    const b = { logs: [], apierr: [], W, H, mobile }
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
    b.ev = async expr => {
        const r = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })
        if (r.result?.exceptionDetails) throw new Error('Auswertung: ' + (r.result.exceptionDetails.exception?.description || r.result.exceptionDetails.text).slice(0, 300))
        return r.result?.result?.value
    }
    await send('Runtime.enable'); await send('Page.enable'); await send('Network.enable'); await send('Log.enable')
    await send('Network.setCookie', { name: api.ck.name, value: api.ck.value, domain: '127.0.0.1', path: '/' })
    await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile })
    if (mobile) await send('Emulation.setTouchEmulationEnabled', { enabled: true })
    b.settle = async () => {
        await sleep(800)
        const t0 = Date.now()
        while (Date.now() - t0 < 20000) {
            const busy = await b.ev(`[...(document.querySelector('.immo-layout')||document.body).querySelectorAll('.v-progress-circular, .v-progress-linear, .v-skeleton-loader')].filter(e=>e.getBoundingClientRect().height>2&&e.getBoundingClientRect().width>2).length + (/Bitte warten/.test(document.body.innerText) ? 1 : 0)`)
            if (!busy) break
            await sleep(500)
        }
        await sleep(1200)
        b.slow = Date.now() - t0 >= 20000 ? await b.ev(`(()=>{const e=[...(document.querySelector('.immo-layout')||document.body).querySelectorAll('.v-progress-circular, .v-progress-linear, .v-skeleton-loader')].find(e=>e.getBoundingClientRect().height>2);return e?(e.className+' in '+(e.parentElement?.className||'')):'Bitte warten'})()`) : false
    }
    b.goto = async url => { b.logs.length = 0; b.apierr.length = 0; await send('Page.navigate', { url: BASE + url }); await sleep(1500); await b.settle() }
    b.route = async loc => {
        // Der Vite-Entwicklungsserver lädt bei neu entdeckten Paketen die Seite einmal neu: dann zur Übersicht zurück und wiederholen
        for (let t = 0; t < 4; t++) {
            b.logs.length = 0; b.apierr.length = 0
            try {
                const ok = await b.ev(`(()=>{const a=document.querySelector('#app')?.__vue_app__;if(!a)return false;a.config.globalProperties.$router.push(${JSON.stringify(loc)});return true})()`)
                if (ok) { await b.settle(); if (await b.ev(`!!document.querySelector('#app')?.__vue_app__`)) return }
            } catch { /* Seite wurde neu geladen */ }
            await sleep(3000); await b.goto('/immobilien')
        }
    }
    b.click = sel => b.ev(`(()=>{const e=document.querySelector(${JSON.stringify(sel)});if(!e)return false;e.scrollIntoView({block:'center'});e.click();return true})()`)
    b.clickText = (sel, text) => b.ev(`(()=>{const e=[...document.querySelectorAll(${JSON.stringify(sel)})].find(x=>x.textContent.trim().includes(${JSON.stringify(text)}));if(!e)return false;e.scrollIntoView({block:'center'});e.click();return true})()`)
    b.text = () => b.ev('document.body.innerText')
    b.shot = async name => {
        // ganze Seite: innerer Scrollbehälter wird zur Aufnahme aufgeklappt
        const h = await b.ev(`(()=>{let m=document.documentElement.scrollHeight;for(const e of document.querySelectorAll('*')){if(e.scrollHeight>e.clientHeight+20&&getComputedStyle(e).overflowY.match(/auto|scroll/))m=Math.max(m,e.scrollHeight+e.getBoundingClientRect().top)}return Math.min(m,5000)})()`)
        await send('Emulation.setDeviceMetricsOverride', { width: W, height: Math.max(H, h), deviceScaleFactor: 1, mobile })
        await sleep(500)
        const r = await send('Page.captureScreenshot', { format: 'png' })
        fs.writeFileSync(path.join(shotDir, name + '.png'), Buffer.from(r.result.data, 'base64'))
        await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile })
    }
    b.close = () => { try { ws.close() } catch { /* */ } proc.kill() }
    return b
}

/** Prüft die aktuelle Seite und schreibt Foto sowie Textauszug */
async function inspect(b, name) {
    const w = b.W
    const file = `${name}-${w}`
    const txt = (await b.ev(`(document.querySelector('.immo-layout')||document.body).innerText`)) || ''
    fs.writeFileSync(path.join(shotDir, file + '.txt'), txt)
    const issues = []
    const bad = b.logs.filter(l => !/favicon|sse|webhook|net::ERR|ResizeObserver|Failed to load resource/.test(l.txt))
    for (const l of bad) issues.push(`${/\[intlify\]|Not found '|vue-i18n/i.test(l.txt) ? 'I18N' : 'KONSOLE'}: ${l.txt.slice(0, 160)}`)
    for (const a of b.apierr.filter(a => a.text !== 'EMAIL_NOT_CONFIGURED')) issues.push(`API ${BAD_API.test(a.text || '') ? 'FEHLER' : 'Hinweis'}: ${a.fn} ${a.text} ${a.msg}`)
    const sus = [...new Set((txt.match(SUSPECT) || []))].filter(s => !/^(immo_dev|oserp_)/.test(s))
    if (sus.length) issues.push('TEXT: ' + sus.slice(0, 12).join(' | '))
    if (b.slow) issues.push('LADEN: endet nicht ' + b.slow)
    if (txt.trim().length < 60) issues.push('LEER: kaum Text')
    const over = await b.ev(`document.documentElement.scrollWidth - document.documentElement.clientWidth`)
    if (over > 1) issues.push(`UEBERLAUF Seite: ${over}px`)
    const clipped = await b.ev(`(()=>{const out=[];for(const e of document.querySelectorAll('.immo-layout *')){const r=e.getBoundingClientRect();if(r.width===0||r.height===0)continue;const s=getComputedStyle(e);if(e.scrollWidth>e.clientWidth+2&&s.overflowX==='visible'&&e.children.length===0&&r.right>window.innerWidth+2)out.push((e.tagName+'.'+String(e.className).split(' ')[0]+': '+e.textContent.trim().slice(0,40)));if(r.right>window.innerWidth+4&&e.children.length===0&&e.textContent.trim())out.push('RAND '+e.tagName+': '+e.textContent.trim().slice(0,40))}return [...new Set(out)].slice(0,6)})()`)
    for (const c of clipped) issues.push('UEBERLAUF: ' + c)
    await b.shot(file)
    if (issues.length) problems++
    console.log(`${issues.length ? 'AUFFALL' : 'OK     '} ${file}${issues.length ? '\n    ' + issues.join('\n    ') : ''}`)
}

const rows = async (entity, filter = [], limit = 50) => (await api.ok('entityList', { entity, filter, limit })).rows || []
const eq = (column, value) => ({ column, op: 'eq', value })

/** Holt alle benötigten Kennungen zur Laufzeit (nichts davon steht im Skript) */
async function discover() {
    const D = {}
    const owners = await rows('owners_immo'); D.owner = owners[0]?.key
    const plots = await rows('plots_immo'); D.plot = plots[0]?.key
    const lease_in = await rows('contracts_immo', [eq('contract_type_code', 'land_lease_in')], 5)
    const lease_out = await rows('contracts_immo', [eq('contract_type_code', 'land_lease_out')], 5)
    D.lease_in = lease_in[0]?.key; D.lease_out = lease_out[0]?.key
    D.residential = (await rows('contracts_immo', [eq('contract_type_code', 'lease_residential')], 5))[0]?.key
    D.commercial = (await rows('contracts_immo', [eq('contract_type_code', 'lease_commercial')], 5))[0]?.key
    const buildings = await rows('buildings_immo', [], 50)
    const units = await rows('units_immo', [], 100)
    const gast = units.find(u => /restaurant|pub|gastro/.test(u.values?.unit_type_code || ''))
    D.units = units
    D.unit = (gast || units[0])?.key
    D.building = buildings[0]?.key
    D.building_gast = gast?.values?.building_id || null
    D.buildings = buildings.map(x => x.key)
    const sets = await rows('settlements_immo', [], 50)
    D.settle_final = sets.find(s => s.values?.status_code === 'final')?.key
    D.settle_draft = sets.find(s => s.values?.status_code === 'draft')?.key
    D.supply = (await rows('supply_contracts_immo', [], 5))[0]?.key
    D.party = (await rows('parties_immo', [], 5))[0]?.key
    D.meter_point = (await rows('meter_points_immo', [], 5))[0]?.key
    D.process = (await rows('processes_immo', [], 5).catch(() => []))[0]?.key
    D.account = D.residential   // Mietkonto = Vertragskennung
    return D
}

const D = await discover()
console.log('Gefunden:', Object.entries(D).filter(([k]) => !['units', 'buildings'].includes(k)).map(([k, v]) => `${k}=${v ?? '-'}`).join(' '))

const R = (name, params) => ({ name, params: params ? Object.fromEntries(Object.entries(params).map(([k, v]) => [k, String(v)])) : undefined })
const TAB_PAGES = new Set(['haus', 'einheit', 'grundstueck', 'pacht', 'eigentuemer'])
// [Abschnitt, Name, Ziel oder null (übersprungen), alle Reiter durchklicken?]
const PAGES = [
    ['uebersicht', 'dashboard', R('immo')],
    ['objekte', 'objekte', R('immo-objects')],
    ['objekte', 'haus', D.building && R('immo-building', { id: D.building }), true],
    ['objekte', 'haus-gaststaette', D.building_gast && D.building_gast !== D.building && R('immo-building', { id: D.building_gast }), true],
    ['objekte', 'einheit', D.unit && R('immo-unit', { id: D.unit }), true],
    ['objekte', 'grundstueck', D.plot && R('immo-plot', { id: D.plot }), true],
    ['objekte', 'eigentuemer', D.owner && R('immo-owner', { id: D.owner }), true],
    ['objekte', 'personen', R('immo-parties')],
    ['objekte', 'person', D.party && R('immo-party', { id: D.party })],
    ['vertraege', 'vertraege', R('immo-contracts')],
    ['vertraege', 'vertrag-wohnraum', D.residential && R('immo-contract', { id: D.residential })],
    ['vertraege', 'vertrag-gewerbe', D.commercial && R('immo-contract', { id: D.commercial })],
    ['vertraege', 'vertrag-pacht-ein', D.lease_in && R('immo-contract', { id: D.lease_in })],
    ['vertraege', 'vertrag-pacht-aus', D.lease_out && R('immo-contract', { id: D.lease_out })],
    ['vertraege', 'mieterhoehungen', R('immo-rent-increases')],
    ['vertraege', 'kautionen', R('immo-deposits')],
    ['geld', 'sollstellungen', R('immo-money-charges')],
    ['geld', 'mieterkonten', R('immo-money-accounts')],
    ['geld', 'mieterkonto', D.account && R('immo-money-account', { id: D.account })],
    ['geld', 'bank', R('immo-money-bank')],
    ['geld', 'mahnwesen', R('immo-money-dunning')],
    ['geld', 'gewinn', R('immo-money')],
    ['geld', 'ausblick', R('immo-money-outlook')],
    ['geld', 'eigentuemerkonto', R('immo-money-owner')],
    ['geld', 'abschluss', R('immo-money-close')],
    ['abrechnung', 'abrechnung', R('immo-billing')],
    ['abrechnung', 'abrechnung-entwurf', D.settle_draft && R('immo-settlement', { id: D.settle_draft }), 'steps'],
    ['abrechnung', 'abrechnung-alt', D.settle_final && R('immo-settlement', { id: D.settle_final }), 'steps'],
    ['zaehler', 'zaehler', R('immo-meters')],
    ['zaehler', 'zaehlerakte', D.meter_point && R('immo-meter-point', { id: D.meter_point })],
    ['zaehler', 'tarifcheck', R('immo-tariff')],
    ['zaehler', 'liefervertrag', D.supply && R('immo-supply-contract', { id: D.supply })],
    ['dokumente', 'dokumente', R('immo-documents')],
    ['dokumente', 'schriftverkehr', R('immo-letters')],
    ['ankauf', 'ankauf', R('immo-acquisition')],
    ['ankauf', 'finanzierung', R('immo-finance')],
    ['ankauf', 'betrieb', R('immo-operations')],
    ['ankauf', 'uebergabe', R('immo-handover')],
    ['aufgaben', 'zu-klaeren', R('immo-clarifications')],
    ['aufgaben', 'rechtspruefung', R('immo-compliance')],
    ['aufgaben', 'fristen', R('immo-reminders')],
    ['aufgaben', 'vorgaenge', R('immo-processes')],
    ['aufgaben', 'vorgang', D.process && R('immo-process', { id: D.process })],
    ['verwaltung', 'einstellungen', R('immo-settings'), true],
    ['verwaltung', 'alle-daten', R('immo-entities-overview')],
    ['assistent', 'assistent', R('immo-wizard')],
]

for (const W of args.width ? [Number(args.width)] : [1400, 390]) {
    const b = await launch({ W, H: W > 600 ? 1000 : 844, mobile: W < 600 })
    await b.goto('/immobilien')
    for (const [part, name, loc, deep] of PAGES) {
        if (only && !only.includes(part) && !only.includes(name)) continue
        if (!loc) { console.log(`ENTFÄLLT ${name} (kein Datensatz gefunden)`); continue }
        try {
            await b.route(loc)
            await inspect(b, name)
            if (deep === true) {
                const tabs = await b.ev(`[...document.querySelectorAll('.immo-layout__body .v-tabs .v-tab, .immo-detail__tabs .v-tab')].map(x=>x.textContent.trim())`)
                for (let i = 0; i < tabs.length; i++) {
                    b.logs.length = 0; b.apierr.length = 0
                    await b.ev(`(()=>{const e=[...document.querySelectorAll('.immo-layout__body .v-tabs .v-tab, .immo-detail__tabs .v-tab')][${i}];e.scrollIntoView({block:'center'});e.click()})()`)
                    await b.settle()
                    await inspect(b, `${name}-reiter${i + 1}`)
                }
            }
        } catch (e) { problems++; console.log(`AUFFALL ${name}-${W}: Ausnahme ${String(e.message).slice(0, 200)}`) }
    }
    // Bedienprobe (nur Lesen bzw. der Tagesabgleich): Selbstprüfung -> Tagesabgleich jetzt ausführen
    if (W > 600 && (!only || only.includes('aktionen'))) {
        try {
            await b.route(R('immo-settings'))
            await b.clickText('.immo-layout__body .v-tab', 'Selbstprüfung'); await b.settle()
            await inspect(b, 'selbstpruefung')
            b.logs.length = 0; b.apierr.length = 0
            const hit = await b.clickText('.immo-layout__body .v-btn', 'Tagesabgleich')
            await b.settle(); await sleep(2500)
            console.log(`Tagesabgleich-Knopf gefunden: ${hit}`)
            await inspect(b, 'tagesabgleich')
            // Haus-Assistent: nur Weiter bis zur Zusammenfassung, nichts anlegen
            await b.route(R('immo-wizard'))
            for (let i = 1; i <= 9; i++) {
                if (!(await b.clickText('.immo-layout__body .v-btn', 'Weiter'))) break
                await sleep(1200)
                if (i === 3 || i === 8) await inspect(b, `assistent-schritt${i + 1}`)
            }
            await inspect(b, 'assistent-vorschau')
        } catch (e) { problems++; console.log('AUFFALL aktionen: ' + String(e.message).slice(0, 200)) }
    }
    b.close()
}
console.log(`\nAuffällige Seiten: ${problems}`)
process.exit(problems ? 1 : 0)
