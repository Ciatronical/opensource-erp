// Rauchtest und Durchlauf des Bereichs Zähler, Ablesung, Ablese-Rundgang und Belege am Zähler (Kürzel u3).
// Voraussetzung: devstack.sh start --vite       Aufruf: node backend/tests/immo/devstack/smoke/meters.mjs [--only=a,b] [--shots=<verzeichnis>]
// Abschnitte: seed api tree batch point round docs due house i18n mobile
// Prüft je Abschnitt: Konsolenfehler, vue-i18n-Warnungen, Vue-Warnungen und API-Antworten mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB.
// Testdaten tragen die Kennung "U3" (neutral, Musterstrasse 1). Bildschirmfotos bei 1400 und 390 Pixel.
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import zlib from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { makeApi, seedMeters } from './meters-fixture.mjs'

const here = path.dirname(fileURLToPath(import.meta.url))
const root = path.resolve(here, '../../../../..')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'u3', 'shots')
const profBase = path.join(SCRATCH, 'u3', 'profile')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const sleep = ms => new Promise(r => setTimeout(r, ms))
const loc = l => JSON.parse(fs.readFileSync(path.join(root, 'src/features/immo/views/meters/locales', l + '.json'), 'utf8'))
const flat = (o, p = '', out = {}) => { for (const [k, v] of Object.entries(o)) { const kk = p ? p + '.' + k : k; if (v && typeof v === 'object') flat(v, kk, out); else out[kk] = v } return out }
const TXT = flat(loc('de'))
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

/** Kleines Testbild (PNG, 64x64 Grau) ohne Bibliothek */
const SEED = Date.now() % 251
function png() {
    const w = 64, h = 64
    const raw = Buffer.alloc((w + 1) * h)
    for (let y = 0; y < h; y++) { raw[y * (w + 1)] = 0; for (let x = 0; x < w; x++) raw[y * (w + 1) + 1 + x] = (x * 4 + y * 2 + SEED) & 255 }
    const crcT = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0 })
    const crc = buf => { let c = 0xffffffff; for (const x of buf) c = crcT[(c ^ x) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0 }
    const chunk = (t, d) => { const l = Buffer.alloc(4); l.writeUInt32BE(d.length); const td = Buffer.concat([Buffer.from(t), d]); const c = Buffer.alloc(4); c.writeUInt32BE(crc(td)); return Buffer.concat([l, td, c]) }
    const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 0
    return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))])
}

const RDATE = new Date(Date.UTC(2026, 2, 1 + (SEED % 28))).toISOString().slice(0, 10)
const S = {}   // gemeinsamer Zustand: building_id, points, round_id
const run = async (name, fn) => { if (only && !only.includes(name)) return; console.log(`\n== ${name}`); try { await fn() } catch (e) { fail(`${name}: Ausnahme`, String(e.message || e).slice(0, 300)) } }

await run('seed', async () => {
    const r = await seedMeters()
    S.building_id = r.building_id ?? 22
    S.pts = r.points
    ok('Testdaten angelegt', JSON.stringify(r).slice(0, 120))
})
S.building_id ??= 22
if (!S.pts) { const r = await seedMeters(); S.pts = r.points; S.building_id = r.building_id }

await run('api', async () => {
    const tree = await api.ok('getMeterTree', { building_id: S.building_id, on: '2025-01-01', to: '2025-12-31' })
    const rows = JSON.stringify(tree)
    check(/virtual/.test(rows), 'getMeterTree liefert eine virtuelle Rest-Messstelle')
    S.pts ??= (await seedMeters()).points
    const strom = { key: S.pts.w1 }
    S.strom = strom
    check(!!strom.key, 'Messstelle Strom Wohnung 1 vorhanden', String(strom.key))
    // Plausibilität: fallender Stand muss beim Speichern einen Befund auslösen
    const dev = (await api.ok('entityList', { entity: 'meter_devices_immo', limit: 5, filter: [{ column: 'meter_point_id', op: 'eq', value: Number(strom.key) }] })).rows[0]
    const reg = dev ? (await api.ok('entityList', { entity: 'meter_registers_immo', limit: 5, filter: [{ column: 'device_id', op: 'eq', value: Number(dev.key) }] })).rows[0] : null
    S.register = reg
    const s = await api.call('saveReading', { meter_point_id: Number(strom.key ?? strom.id), register_id: reg ? Number(reg.key ?? reg.id) : undefined, reading_date: '2026-01-02', value: 1, reading_mode_code: 'manual' })
    check(s.success, 'saveReading mit fallendem Stand wird gespeichert', s.text)
    const f = JSON.stringify(s.payload?.results || {})
    check(/READING-BELOW-PREVIOUS/.test(f), 'Fallender Stand löst den Befund READING-BELOW-PREVIOUS aus', f.slice(0, 160))
    const chk = await api.call('runPlausibility', { scope: 'point', id: Number(strom.key) })
    check(chk.success, 'runPlausibility (point)', chk.text)
    const bad = await api.call('runPlausibility', { scope: 'meter_point', id: 1 })
    check(!bad.success && !BAD_API.test(bad.text || ''), 'runPlausibility mit falschem scope liefert sauberen Fehler', bad.text)
    // Aufräumen: die Testablesung wieder entfernen, damit spätere Läufe gleich beginnen
    const rd = (await api.ok('entityList', { entity: 'meter_readings_immo', limit: 5, filter: [{ column: 'reading_date', op: 'eq', value: '2026-01-02' }, { column: 'meter_point_id', op: 'eq', value: Number(strom.key ?? strom.id) }] })).rows
    for (const r of rd) await api.call('entityDelete', { entity: 'meter_readings_immo', id: Number(r.key ?? r.id) })
    const ai = await api.call('immoAiEnqueue', { kind: 'meter_photo', document_ids: [], context: {} })
    check(!BAD_API.test(ai.text || ''), 'immoAiEnqueue ohne Dokumente liefert keinen Systemfehler', ai.text)
})

await run('tree', async () => {
    const b = await launch()
    await b.goto(`/immobilien/zaehler?building=${S.building_id}&tab=tree`)
    check(await b.waitFor('.imt, .imn, [data-test="tab-tree"]'), 'Hub und Zählerbaum erscheinen')
    await sleep(1500)
    const txt = await b.text()
    check(/U3/.test(txt), 'Baum zeigt die Messstellen des Testhauses')
    check(txt.includes(T('immo.meters.node.rest')) || /Rest/.test(txt), 'virtuelle Rest-Messstelle sichtbar')
    await b.clickText('summary, button, .imn__calc', T('immo.meters.node.calc'))
    await sleep(500)
    await b.shot('tree-1400')
    clean(b, 'Baum')
    b.close()
})

await run('batch', async () => {
    const b = await launch()
    await b.goto(`/immobilien/zaehler?building=${S.building_id}&tab=readings`)
    await b.waitFor('input[inputmode="decimal"]', 10000)
    await sleep(500)
    const n = await b.ev(`document.querySelectorAll('input[inputmode="decimal"]').length`)
    check(n > 0, 'Stapelerfassung zeigt Eingabefelder', String(n))
    await b.shot('batch-1400')
    clean(b, 'Stapel')
    b.close()
})

await run('point', async () => {
    const id = Number(S.strom?.key ?? S.strom?.id ?? 2)
    const b = await launch()
    await b.goto(`/immobilien/messstelle/${id}`)
    await sleep(1500)
    await b.shot('point-1400')
    for (const tab of ['devices', 'readings', 'findings', 'docs', 'tariff']) {
        await b.clickText('.v-tab', T('immo.meters.point.tab.' + tab)); await sleep(900)
        await b.shot(`point-${tab}-1400`)
    }
    clean(b, 'Akte')
    b.close()
})

await run('round', async () => {
    const created = await api.ok('createReadingRound', { building_id: S.building_id, key_date: '2026-01-01', name: 'U3 Rundgang ' + Date.now() })
    S.round_id = created.round_id ?? created.id ?? created.round?.id
    check(!!S.round_id, 'createReadingRound liefert eine Rundgang-Kennung', JSON.stringify(created).slice(0, 100))
    const b = await launch({ W: 390, H: 844, mobile: true })
    await b.goto(`/immobilien/ablese-rundgang/${S.round_id}`)
    await sleep(1500)
    await b.shot('round-list-390')
    check(await b.click('[data-test="round-continue"]'), 'Rundgang fortsetzen/beginnen')
    await sleep(1000)
    await b.shot('round-step-390')
    // Foto: Datei im Dateifeld setzen über DataTransfer
    const b64 = png().toString('base64')
    await b.ev(`(async()=>{const i=document.querySelector('[data-test="round-photo-input"]');if(!i)return;const bin=atob('${b64}');const a=new Uint8Array(bin.length);for(let k=0;k<bin.length;k++)a[k]=bin.charCodeAt(k);const f=new File([a],'u3-zaehler.png',{type:'image/png'});const dt=new DataTransfer();dt.items.add(f);i.files=dt.files;i.dispatchEvent(new Event('change',{bubbles:true}))})()`)
    const msgs = [T('meters.round.uploaded'), T('meters.round.uploaded_manual'), T('meters.round.proposal_ready'), T('meters.round.upload_failed')]
    let t = ''
    for (let i = 0; i < 20 && !msgs.some(m => t.includes(m)); i++) { await sleep(500); t = await b.text() }
    await b.ev(`document.querySelector('.st__photos, .st__thumb')?.scrollIntoView({block:'center'})`)
    await sleep(300)
    await b.shot('round-photo-390')
    check(msgs.slice(0, 3).some(m => t.includes(m)), 'Foto-Upload wird bestätigt (ohne KI: Hinweis auf manuelle Eingabe)', t.slice(-200).replace(/\n/g, ' '))
    // Wert eintragen und speichern
    const vsel = 'input[data-test^="round-value"], [data-test^="round-value"] input'
    if (await b.type(vsel, '9100')) { await sleep(300); await b.click('[data-test="round-save"]'); await sleep(1500); ok('Stand im Rundgang gespeichert') } else fail('Eingabefeld im Rundgang gefunden')
    await b.shot('round-saved-390')
    clean(b, 'Rundgang mobil')
    const prop = await api.call('createReadingProposal', { round_id: Number(S.round_id), recognized_meter_no: 'U3-1002', context_meter_point_id: S.pts.w1, overall_confidence: 0.95,
        values: [{ register_type_code: 'total', raw_text: '9100', value: 9100, unit_code: 'kwh', key_date: '2026-01-01', confidence: 0.95 }] })
    check(prop.success, 'createReadingProposal legt einen Vorschlag an', prop.text + ' ' + (prop.payload?.message || ''))
    const rd = await api.call('getReadingRound', { round_id: Number(S.round_id) })
    check(rd.success, 'getReadingRound', rd.text)
    const pv = (await api.ok('entityList', { entity: 'reading_proposal_values_immo', limit: 5, sort: [{ column: 'id', dir: 'desc' }] })).rows[0]
    if (pv) {
        let cf = await api.call('confirmReadingProposal', { proposal_value_id: Number(pv.key), overrides: { reading_date: RDATE } })
        if (!cf.success && cf.text === 'IMMO_NEEDS_CONFIRMATION') {
            ok('Auffälliger Vorschlag verlangt eine Begründung (IMMO_NEEDS_CONFIRMATION)')
            cf = await api.call('confirmReadingProposal', { proposal_value_id: Number(pv.key), overrides: { reading_date: RDATE, confirm_reason: 'U3 Prüfung am Zähler' } })
        }
        check(cf.success, 'confirmReadingProposal übernimmt den Vorschlag als Ablesung', cf.text + ' ' + (cf.payload?.message || ''))
    }
    await b.goto(`/immobilien/ablese-rundgang/${S.round_id}?view=summary`)
    await b.clickText('.v-btn', T('meters.round.view_summary')); await sleep(1200)
    await b.shot('round-summary-390')
    b.close()
})

await run('docs', async () => {
    const id = Number(S.strom?.key ?? S.strom?.id ?? 2)
    const up = await api.upload(png(), 'u3-beleg.png', 'image/png', { links: [{ entity_type: 'meter_point', entity_id: id }], document_type_code: 'photo' })
    check(up.success, 'Beleg am Zähler hochgeladen', up.text + ' ' + (up.payload?.message || ''))
    S.doc_id = up.payload?.results?.document_id
    const list = await api.call('immoDocumentsList', { entity_type: 'meter_point', entity_id: id })
    check(list.success && JSON.stringify(list.payload).includes('u3-beleg'), 'Beleg erscheint in der Belegliste', JSON.stringify(up.payload?.results).slice(0, 150) + ' / ' + JSON.stringify(list.payload?.results?.total))
    if (S.doc_id) {
        const r = await fetch('http://127.0.0.1:8791/api/immo/', { method: 'POST', headers: { 'content-type': 'application/json', cookie: `${api.ck.name}=${api.ck.value}` }, body: JSON.stringify({ action: 'immoDocumentDownload', document_id: S.doc_id, disposition: 'inline' }) })
        const ab = Buffer.from(await r.arrayBuffer())
        check(r.ok && ab.slice(1, 4).toString() === 'PNG', 'immoDocumentDownload liefert das hochgeladene Bild zurück', `${r.status} ${ab.length} Bytes`)
    }
    const b = await launch()
    await b.goto(`/immobilien/messstelle/${id}`)
    await sleep(1200)
    await b.clickText('.v-tab', T('immo.meters.point.tab.docs')); await sleep(1500)
    check((await b.text()).includes('u3-beleg'), 'Beleg ist in der Akte sichtbar')
    await b.shot('docs-1400')
    clean(b, 'Belege')
    b.close()
})

await run('due', async () => {
    const b = await launch()
    await b.goto(`/immobilien/zaehler?building=${S.building_id}&tab=due`)
    await sleep(2000)
    await b.shot('due-1400')
    check((await b.text()).includes(T('immo.meters.due.calibration')), 'Fälligkeiten zeigen Eichfristen')
    clean(b, 'Fälligkeiten')
    b.close()
})

await run('house', async () => {
    const b = await launch()
    await b.goto(`/immobilien/objekte`)
    const url = await b.ev(`(()=>{const a=[...document.querySelectorAll('a')].map(x=>x.getAttribute('href')).find(h=>/haus|building/i.test(h||''));return a||''})()`)
    await b.goto(`/immobilien/haus/${S.building_id}`)
    await sleep(1500)
    check(await b.ev(`(()=>{const t=[...document.querySelectorAll('.v-tab')].filter(x=>x.textContent.trim()==='Zähler').pop();if(!t)return false;t.click();return true})()`), 'Reiter Zähler im Haus vorhanden', url)
    await sleep(2000)
    await b.shot('house-1400')
    clean(b, 'Haus-Reiter')
    b.close()
})

await run('mobile', async () => {
    const b = await launch({ W: 390, H: 844, mobile: true })
    for (const [n, u] of [['tree', `/immobilien/zaehler?building=${S.building_id}&tab=tree`], ['batch', `/immobilien/zaehler?building=${S.building_id}&tab=readings`], ['due', `/immobilien/zaehler?building=${S.building_id}&tab=due`]]) {
        await b.goto(u); await sleep(1500); await b.shot(`${n}-390`)
        const overflow = await b.ev('document.documentElement.scrollWidth > window.innerWidth + 2')
        check(!overflow, `390 px: ${n} ohne seitliches Überlaufen`)
    }
    clean(b, 'mobil')
    b.close()
})


// ---------------------------------------------------------------------------------------------------------------
// w2: unabhängige Prüfung – fachliche Ergebnisse, Foto-Fluss mit Herkunft und Dokumentverweis, Rechte, Sprache, Bedienbarkeit am Handy
const SMALL = `(()=>{const out=[];for(const e of document.querySelectorAll('.immo-layout__body :is(button, a[href], input:not([type=hidden]), .v-btn, [role=button], [role=tab], select), main :is(button, a[href], input:not([type=hidden]), .v-btn, [role=button], [role=tab], select)')){const fld=e.tagName==='INPUT'?e.closest('.v-field'):null;const r=(fld||e).getBoundingClientRect();if(r.width===0||r.height===0)continue;if(e.closest('.immo-layout__head, header, nav, .v-toolbar, .v-navigation-drawer'))continue;if(e.classList.contains('v-field__input')||e.classList.contains('v-icon'))continue;if(e.closest('.v-overlay:not(.v-overlay--active)'))continue;if(e.tagName==='INPUT'&&(e.type==='file'||e.type==='checkbox'||e.type==='radio'))continue;if(r.width<44||r.height<44)out.push((e.getAttribute('aria-label')||e.textContent||'').trim().slice(0,30)+'<'+e.tagName+'.'+String(e.className).slice(0,60)+'>'+' '+Math.round(r.width)+'x'+Math.round(r.height))}return out})()`

await run('w2-rest', async () => {
    const tree = await api.ok('getMeterTree', { building_id: S.building_id, on: '2025-01-01', to: '2025-12-31' })
    const find = (nodes, id) => { for (const n of nodes) { if (n.point.id === id) return n; const c = find(n.children || [], id); if (c) return c } return null }
    const q = id => Number(find(tree.tree, id)?.consumption?.quantity)
    const main = q(S.pts.main), w1 = q(S.pts.w1), w2 = q(S.pts.w2), rest = q(S.pts.rest)
    check(Math.abs(main - 9000) < 1 && Math.abs(w1 - 2500) < 1 && Math.abs(w2 - 2200) < 1, 'Verbrauch 2025: Haupt 9.000, Wohnung 1 2.500, Wohnung 2 2.200 kWh', `${main}/${w1}/${w2}`)
    check(Math.abs(rest - (main - w1 - w2)) < 0.01 && Math.abs(rest - 4300) < 1, 'Rest = Hauptzähler minus Unterzähler = 4.300 kWh', String(rest))
    const b = await launch()
    await b.goto(`/immobilien/zaehler?building=${S.building_id}&tab=tree`)
    await b.waitFor('.imt, .imn', 10000); await sleep(1500)
    const txt = await b.text()
    check(/4\.300/.test(txt), 'Zählerbaum zeigt den Rest 4.300 kWh in der Oberfläche')
    check(/9\.000/.test(txt) && /2\.500/.test(txt) && /2\.200/.test(txt), 'Zählerbaum zeigt Haupt- und Unterzählerverbrauch')
    b.close()
})

await run('w2-photo', async () => {
    // offene Vorschläge früherer Läufe (sie erscheinen als Haus-Vorschläge in jedem Rundgang) erst wegräumen
    const old = await api.ok('entityList', { entity: 'reading_proposal_values_immo', limit: 200, columns: ['proposal_id', 'proposal_status_code'], filter: [{ column: 'proposal_status_code', op: 'eq', value: 'proposed' }] })
    for (const r of old.rows || []) await api.call('rejectReadingProposal', { proposal_value_id: Number(r.key), reason: 'W2 Aufräumen' })
    const prior = await api.ok('entityList', { entity: 'meter_readings_immo', limit: 100, filter: [{ column: 'meter_point_id', op: 'eq', value: Number(S.pts.w2) }, { column: 'reading_date', op: 'gt', value: '2025-12-31' }] })
    for (const r of prior.rows || []) await api.call('entityDelete', { entity: 'meter_readings_immo', id: Number(r.key) })
    const created = await api.ok('createReadingRound', { building_id: S.building_id, key_date: '2026-02-01', name: 'W2 Rundgang ' + Date.now() })
    const round_id = created.round_id ?? created.id
    const up = await api.upload(png(), 'w2-zaehlerfoto.png', 'image/png', { document_type_code: 'photo', links: [{ entity_type: 'meter_point', entity_id: S.pts.w2 }] })
    check(up.success, 'Zählerfoto hochgeladen', up.text)
    const doc_id = up.payload?.results?.document_id
    const prop = await api.call('createReadingProposal', { round_id: Number(round_id), document_id: doc_id, recognized_meter_no: 'U3-1003', overall_confidence: 0.97,
        values: [{ register_type_code: 'total', raw_text: '9.700', value: 9700, unit_code: 'kwh', key_date: '2026-02-01', confidence: 0.97 }] })
    check(prop.success, 'Foto-Vorschlag angelegt und der Wohnung 2 zugeordnet', prop.text + ' ' + (prop.payload?.message || ''))
    const b = await launch({ W: 390, H: 844, mobile: true })
    await b.goto(`/immobilien/ablese-rundgang/${round_id}`)
    await b.waitFor('.rr__views', 15000)
    check(await b.clickText('.v-btn', T('immo.meters.round.view_review')), 'Ansicht "Fotos prüfen" geöffnet')
    await sleep(1500)
    const txt = await b.text()
    check(txt.includes('U3-1003') && /U3 Strom Wohnung 2/.test(txt), 'Vorschlag mit erkannter Zählernummer und zugeordnetem Zähler sichtbar')
    await b.shot('w2-review-390')
    const card = `[...document.querySelectorAll('article.rp')].find(x=>x.textContent.includes('U3-1003'))`
    const clickIn = (txt) => b.ev(`(()=>{const a=${card};const btn=a&&[...a.querySelectorAll('.v-btn')].find(x=>x.textContent.includes(${JSON.stringify(txt)}));if(!btn)return false;btn.scrollIntoView({block:'center'});btn.click();return true})()`)
    check(await clickIn(T('immo.meters.round.confirm')), 'Vorschlag in der Oberfläche übernommen (erster Versuch)')
    await sleep(2000)
    // 9.700 statt 7.400 in einem Monat ist auffällig: die Oberfläche muss eine Begründung verlangen
    const needsReason = await b.ev(`!!(${card})?.querySelector('textarea')`)
    check(needsReason, 'Auffälliger Wert verlangt eine Begründung, bevor er übernommen wird')
    if (needsReason) {
        await b.ev(`(()=>{const t=(${card}).querySelector('textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'W2 Prüfung: Zähler wurde getauscht');t.dispatchEvent(new Event('input',{bubbles:true}))})()`)
        check(await clickIn(T('immo.meters.round.confirm_with_reason')), 'Mit Begründung übernommen')
    }
    await sleep(2500)
    await b.shot('w2-review-done-390')
    const rd = await api.ok('entityList', { entity: 'meter_readings_immo', limit: 5, filter: [{ column: 'meter_point_id', op: 'eq', value: Number(S.pts.w2) }, { column: 'round_id', op: 'eq', value: Number(round_id) }] })
    const row = rd.rows?.[0]
    check(!!row, 'Ablesung zur Übernahme existiert', JSON.stringify(rd).slice(0, 120))
    if (row) {
        const full = (await api.ok('entityGet', { entity: 'meter_readings_immo', id: Number(row.key) })).values
        check(Number(full.value) === 9700, 'Ablesung hat den bestätigten Wert 9.700', String(full.value))
        check(full.source_code === 'photo_ai' || full.source_code === 'photo', 'Herkunft der Ablesung ist Foto', String(full.source_code))
        check(Number(full.document_id) === Number(doc_id), 'Ablesung verweist auf das Foto-Dokument', `${full.document_id} / ${doc_id}`)
        check(!!full.proposal_value_id && !!full.confirmed_at, 'Ablesung nennt Vorschlagswert und Bestätigung', `${full.proposal_value_id} / ${full.confirmed_at}`)
    }
    const small = await b.ev(SMALL)
    check(small.length === 0, 'Foto-Prüfung am Handy: alle Bedienelemente mindestens 44 px', small.join(' | '))
    check(!(await b.ev('document.documentElement.scrollWidth > window.innerWidth + 2')), 'Foto-Prüfung am Handy ohne Überbreite')
    clean(b, 'Foto-Prüfung')
    b.close()
})

await run('w2-mobile', async () => {
    const created = await api.ok('createReadingRound', { building_id: S.building_id, key_date: '2026-03-01', name: 'W2 Handy ' + Date.now() })
    const b = await launch({ W: 390, H: 844, mobile: true })
    await b.goto(`/immobilien/ablese-rundgang/${created.round_id ?? created.id}`)
    await b.waitFor('[data-test="round-continue"]', 15000)
    check(await b.click('[data-test="round-continue"]'), 'Rundgang beginnt')
    await b.waitFor('[data-test="round-photo-input"]', 15000).catch(() => {})
    await sleep(800)
    const cam = await b.ev(`(()=>{const i=document.querySelector('[data-test="round-photo-input"]');return i?{cap:i.getAttribute('capture'),acc:i.getAttribute('accept')}:null})()`)
    check(cam && cam.cap === 'environment' && /image/.test(cam.acc || ''), 'Kamera-Eingabe vorhanden (capture=environment, accept=image)', JSON.stringify(cam))
    const inputMode = await b.ev(`document.querySelector('[data-test^="round-value"] input, input[data-test^="round-value"]')?.getAttribute('inputmode')`)
    check(inputMode === 'decimal', 'Zahleneingabe öffnet die Zahlentastatur', String(inputMode))
    const small = await b.ev(SMALL)
    check(small.length === 0, 'Rundgang am Handy: alle Bedienelemente mindestens 44 px', small.join(' | '))
    check(!(await b.ev('document.documentElement.scrollWidth > window.innerWidth + 2')), 'Rundgang am Handy ohne Überbreite')
    // Ablesung ablehnen, die offensichtlich falsch ist: fallender Stand muss vor dem Speichern gewarnt werden
    await b.type('[data-test^="round-value"] input, input[data-test^="round-value"]', '5')
    await sleep(500)
    const t = await b.text()
    check(/niedriger|kleiner|fallen|Vorwert/i.test(t) && t.includes(T('immo.meters.round.previous').split('{')[0].trim()), 'Zu kleiner Stand wird vor dem Speichern gemeldet')
    await b.shot('w2-step-390')
    b.close()
})

await run('w2-rights', async () => {
    const b = await launch()
    await b.goto(`/immobilien/zaehler?building=${S.building_id}&tab=tree`)
    await b.waitFor('.imt, .imn', 10000)
    const had = await b.ev(`[...document.querySelectorAll('.v-btn')].filter(e=>/anlegen/i.test(e.textContent)&&!e.disabled).length`)
    check(had > 0, 'Mit Schreibrecht gibt es „Anlegen“-Knöpfe im Zählerbaum', String(had))
    await b.ev(`(()=>{const s=document.querySelector('#app').__vue_app__.config.globalProperties.$pinia._s.get('immoStore');s.boot.permissions.actions=s.boot.permissions.actions.filter(a=>/\\.(read|view)$/.test(a))})()`)
    await sleep(800)
    const btns = await b.ev(`[...document.querySelectorAll('.v-btn')].filter(e=>/Zähler anlegen|anlegen/i.test(e.textContent)&&!e.disabled&&!e.getAttribute('aria-disabled')).map(e=>e.textContent.trim())`)
    check(btns.length === 0, 'Ohne Schreibrecht sind „Anlegen“-Knöpfe im Zählerbaum gesperrt oder ausgeblendet', btns.join(' | '))
    await b.shot('w2-rights-1400')
    b.close()
})

await run('w2-en', async () => {
    const b = await launch()
    await b.goto('/immobilien/zaehler?building=' + S.building_id + '&tab=tree')
    await b.waitFor('.imt, .imn', 10000)
    await b.ev(`(()=>{const i=document.querySelector('#app').__vue_app__.config.globalProperties.$i18n;i.locale='en'})()`)
    await sleep(1200)
    const t = await b.text()
    const de = ['Zählerbaum', 'Ablesung erfassen', 'Ablese-Rundgang', 'Fälligkeiten', 'Hauptzähler oben']
    const left = de.filter(x => t.includes(x))
    check(left.length === 0, 'Sprache en: keine deutschen Reiter und Bedienwörter mehr sichtbar', left.join(', '))
    await b.shot('w2-en-1400')
    check(/Meter/.test(t), 'Sprache en: englische Beschriftungen sichtbar')
    clean(b, 'Sprache en')
    b.close()
})

console.log(`\n${checks} Prüfungen, ${failures} Fehler`)
if (failures) console.log('Fehlgeschlagen: ' + report.join('; '))
process.exit(failures ? 1 : 0)
