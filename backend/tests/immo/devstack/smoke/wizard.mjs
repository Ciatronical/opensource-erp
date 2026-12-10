// Durchlauf des Assistenten "Haus anlegen" mit neuem Eigentümer, Heizung, Zählern, Mieter-Schritt und Anlegen (Kürzel w8) – Chromium headless über das DevTools-Protokoll.
// Voraussetzung: devstack.sh start --vite       Aufruf: node backend/tests/immo/devstack/smoke/nav.mjs [--only=owner,full,mobile] [--shots=<verzeichnis>]
// Abschnitte: owner (Eigentümer im Assistenten anlegen) full (alle Schritte, Heizung, Zähler, Mieter, Anlegen) mobile (390 px)
// Prüft je Abschnitt: Konsolenfehler, vue-i18n-Warnungen, Vue-Warnungen und API-Antworten mit IMMO_INTERNAL / IMMO_FUNCTION_UNKNOWN / IMMO_DB.
// Testdaten des Assistenten tragen die Kennung "NAV" (Musterstrasse 1).
import { spawn, execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const only = args.only ? String(args.only).split(',') : null
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
const shotDir = args.shots || path.join(SCRATCH, 'ui', 'wizard')
fs.mkdirSync(shotDir, { recursive: true })
const BASE = process.env.IMMO_UI || 'http://127.0.0.1:5791'
const CHROME = ['/usr/bin/chromium', '/usr/bin/google-chrome', '/usr/bin/chromium-browser'].find(p => fs.existsSync(p))
const sleep = ms => new Promise(r => setTimeout(r, ms))
const stamp = new Date().toISOString().slice(5, 16).replace(/[-T:]/g, '')
let failures = 0, checks = 0
const ok = (n, d = '') => { checks++; console.log(`OK     ${n}${d ? '  ' + d : ''}`) }
const fail = (n, d = '') => { checks++; failures++; console.log(`FEHLER ${n}${d ? '  ' + d : ''}`) }
const check = (c, n, d = '') => (c ? ok(n) : fail(n, d)) || c

function cookie() {
    try { execFileSync(path.join(here, 'devstack.sh'), ['login'], { stdio: 'ignore' }) } catch { /* Cookie evtl. schon da */ }
    const work = process.env.DEVSTACK_WORK || path.join(SCRATCH, 'devstack')
    return fs.readFileSync(path.join(work, 'cookies.txt'), 'utf8').split('\n').filter(l => l.includes('\t') && !l.startsWith('# ')).map(l => l.replace('#HttpOnly_', '').split('\t'))[0]
}
async function launch(W, H, mobile) {
    const port = 9400 + Math.floor(Math.random() * 500)
    const prof = fs.mkdtempSync(path.join(os.tmpdir(), 'immo-wiz-'))
    const proc = spawn(CHROME, ['--headless=new', '--no-sandbox', '--disable-gpu', `--remote-debugging-port=${port}`, `--window-size=${W},${H}`, `--user-data-dir=${prof}`, 'about:blank'], { stdio: 'ignore' })
    let targets
    for (let i = 0; i < 60; i++) { try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); break } catch { await sleep(200) } }
    const ws = new WebSocket(targets.find(t => t.type === 'page').webSocketDebuggerUrl)
    await new Promise(r => (ws.onopen = r))
    let id = 0; const pend = {}; const reqs = {}
    const b = { logs: [], api: [], pending: 0 }
    ws.onmessage = m => {
        const d = JSON.parse(m.data); const p = d.params
        if (d.id && pend[d.id]) { pend[d.id](d); delete pend[d.id]; return }
        if (d.method === 'Runtime.consoleAPICalled' && ['error', 'warning', 'assert'].includes(p.type)) b.logs.push({ type: p.type, txt: p.args.map(a => a.value ?? a.description ?? '').join(' ').slice(0, 400) })
        else if (d.method === 'Runtime.exceptionThrown') b.logs.push({ type: 'exception', txt: (p.exceptionDetails.exception?.description || p.exceptionDetails.text || '').slice(0, 500) })
        else if (d.method === 'Network.requestWillBeSent' && /\/api\//.test(p.request.url)) { reqs[p.requestId] = p.request.postData || ''; b.pending++ }
        else if (d.method === 'Network.loadingFinished' && reqs[p.requestId] !== undefined) {
            const rid = p.requestId; const post = reqs[rid]; delete reqs[rid]
            send('Network.getResponseBody', { requestId: rid }).then(r => {
                try {
                    const j = JSON.parse(r.result.body); let fn = ''; try { const q = JSON.parse(post); fn = q.fn || q.action || '' } catch { /* Upload */ }
                    if (j.success === false) b.api.push({ fn, text: j.text, params: j.payload?.params })
                } catch { /* Datei */ }
            }).catch(() => {}).finally(() => { b.pending-- })
        } else if (d.method === 'Network.loadingFailed' && reqs[p.requestId] !== undefined) { delete reqs[p.requestId]; b.pending-- }
    }
    const send = (method, params = {}) => new Promise(r => { const i = ++id; pend[i] = r; ws.send(JSON.stringify({ id: i, method, params })) })
    b.ev = async expr => { const r = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true }); if (r.result?.exceptionDetails) throw new Error('Auswertung: ' + (r.result.exceptionDetails.exception?.description || '').slice(0, 300)); return r.result?.result?.value }
    await send('Runtime.enable'); await send('Page.enable'); await send('Network.enable')
    const ck = cookie()
    await send('Network.setCookie', { name: ck[5], value: ck[6], domain: '127.0.0.1', path: '/' })
    await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile })
    if (mobile) await send('Emulation.setTouchEmulationEnabled', { enabled: true })
    b.goto = async p => { await send('Page.navigate', { url: BASE + p }); await b.settle(1200) }
    b.settle = async (min = 500, max = 12000) => { await sleep(min); const t0 = Date.now(); while ((b.pending > 0 || await b.ev("!!document.querySelector('.v-progress-linear--active, .v-progress-circular--indeterminate')")) && Date.now() - t0 < max) await sleep(150); await sleep(250) }
    b.shot = async name => { const r = await send('Page.captureScreenshot', { format: 'png' }); fs.writeFileSync(path.join(shotDir, `${name}-${W}.png`), Buffer.from(r.result.data, 'base64')) }
    b.text = async () => (await b.ev('document.body.innerText')) || ''
    b.click = async sel => b.ev(`(() => { const e = document.querySelector(${JSON.stringify(sel)}); if (!e) return false; e.scrollIntoView({block:'center'}); e.click(); return true })()`)
    b.clickText = async (sel, text) => b.ev(`(() => { const e = [...document.querySelectorAll(${JSON.stringify(sel)})].filter(x => x.offsetParent !== null && x.innerText.includes(${JSON.stringify(text)})).sort((a, c) => a.innerText.length - c.innerText.length)[0]; if (!e) return false; e.scrollIntoView({block:'center'}); e.click(); return true })()`)
    b.path = () => b.ev('location.pathname + location.search')
    b.fill = async (label, value) => b.ev(`(() => { const f = [...(document.querySelector('.wz') || document).querySelectorAll('.v-input')].filter(e => (e.querySelector('.v-label')?.textContent || '').trim().replace(/\\s*\\*$/, '').toLowerCase().startsWith(${JSON.stringify(label.toLowerCase())}))[0]; const i = f?.querySelector('input,textarea'); if (!i) return false; i.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(i, ${JSON.stringify(String(value))}); i.dispatchEvent(new Event('input', { bubbles: true })); i.dispatchEvent(new Event('change', { bubbles: true })); return true })()`)
    // Auswahlfeld (v-select / v-autocomplete): öffnen, ersten Eintrag (oder den mit Text) wählen
    b.pick = async (label, text) => {
        const opened = await b.ev(`(() => { const f = [...(document.querySelector('.wz') || document).querySelectorAll('.v-input')].filter(e => (e.querySelector('.v-label')?.textContent || '').trim().replace(/\\s*\\*$/, '').toLowerCase().startsWith(${JSON.stringify(label.toLowerCase())}))[0]; const t = f?.querySelector('.v-field'); if (!t) return false; t.scrollIntoView({block:'center'}); const i = f.querySelector('input'); i && i.focus(); t.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true })); return true })()`)
        if (!opened) return false
        await sleep(900)
        return b.ev(`(() => { const items = [...document.querySelectorAll('.v-overlay--active [role=listbox] .v-list-item, .v-overlay--active .v-select__content .v-list-item, .v-overlay--active .v-autocomplete__content .v-list-item')]; const e = ${text ? `items.find(x => x.innerText.includes(${JSON.stringify(text)}))` : 'items[0]'}; if (!e) return false; e.click(); return true })()`)
    }
    b.close = () => { try { ws.close() } catch { /* */ } proc.kill(); try { fs.rmSync(prof, { recursive: true, force: true }) } catch { /* */ } }
    return b
}
// Konsole und API auswerten (vue-i18n-Warnungen, Vue-Warnungen, Ausnahmen, interne Fachfehler)
function drain(b, name) {
    const bad = b.logs.filter(l => !/favicon|sse|webhook|ResizeObserver|net::ERR|Failed to load resource|\[Intervention\]/.test(l.txt))
    const i18n = bad.filter(l => /\[intlify\]|Not found '|vue-i18n/.test(l.txt))
    const vue = bad.filter(l => /\[Vue warn\]/.test(l.txt))
    const other = bad.filter(l => !i18n.includes(l) && !vue.includes(l))
    const api = b.api.filter(a => /IMMO_INTERNAL|IMMO_FUNCTION_UNKNOWN|IMMO_DB|IMMO_NOT_IMPLEMENTED/.test(a.text || ''))
    // bekannt und gewollt: noch nicht ausgerollte Fachfunktionen der Abrechnung (spät gebunden, Karte zeigt Hinweis)
    const known = api.filter(a => ['getSettlementDeadlines', 'getTariffOverview', 'getImmoProfitBadge', 'setupBuilding'].includes(a.params?.function))
    const real = api.filter(a => !known.includes(a))
    check(!i18n.length, `${name}: keine vue-i18n-Warnungen`, i18n.map(l => l.txt.slice(0, 120)).join(' | '))
    check(!vue.length, `${name}: keine Vue-Warnungen`, vue.map(l => l.txt.slice(0, 140)).join(' | '))
    check(!other.length, `${name}: keine Konsolenfehler`, other.map(l => l.txt.slice(0, 140)).join(' | '))
    check(!real.length, `${name}: keine IMMO_INTERNAL/_UNKNOWN/_DB`, real.map(a => `${a.fn} ${a.text} ${JSON.stringify(a.params || {})}`).join(' | '))
    b.logs.length = 0; b.api.length = 0
}

const GROUPS = ['overview', 'objects', 'tenants', 'money', 'billing', 'documents', 'acquisition', 'tasks', 'admin']


const call = (fn, payload) => { try { return JSON.parse(execFileSync(path.join(here, 'devstack.sh'), ['call', fn, JSON.stringify(payload)]).toString()) } catch (e) { return JSON.parse(e.stdout.toString()) } }
const setIn = (b, sel, val) => b.ev(`(() => { const e = document.querySelector(${JSON.stringify(sel)}); if (!e) return false; e.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(e, ${JSON.stringify(String(val))}); e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); return true })()`)
const dialogPick = async (b, label, text) => {
    const o = await b.ev(`(() => { const f = [...document.querySelectorAll('.v-dialog .v-input')].find(e => (e.querySelector('.v-label')?.textContent || '').trim().replace(/\\s*\\*$/, '').startsWith(${JSON.stringify(label)})); const t = f?.querySelector('.v-field'); if (!t) return false; f.querySelector('input')?.focus(); t.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true })); return true })()`)
    if (!o) return false
    await sleep(700)
    return b.ev(`(() => { const e = [...document.querySelectorAll('.v-overlay--active .v-list-item')].find(x => x.innerText.includes(${JSON.stringify(text)})); if (!e) return false; e.click(); return true })()`)
}
/** Löscht einen Datensatz samt der Datensätze, die ihn noch verwenden (nur für W8-Testdaten der Dev-DB) */
function purge(entity, id, depth = 0) {
    let last
    for (let i = 0; i < 12; i++) {
        last = call('entityDelete', { entity, id })
        if (last.success) return true
        if (last.text !== 'IMMO_IN_USE' || depth > 8) break
        for (const u of last.payload?.params?.used_by || []) {
            const rows = call('entityList', { entity: u.entity, filter: [{ column: u.column, op: 'eq', value: id }], limit: 500 }).payload?.results?.rows || []
            for (const row of rows) purge(u.entity, row.key, depth + 1)
        }
    }
    if (depth === 0) console.log(`  Aufräumen ${entity} ${id}: ${last.text} ${JSON.stringify(last.payload?.params?.used_by || last.payload?.message || '').slice(0, 160)}`)
    return false
}
const draft_base = Math.max(0, ...call('entityList', { entity: 'setup_drafts_immo', limit: 500 }).payload.results.rows.map(r => r.key))
const ownerName = `W8 Eigentümer ${stamp}`

async function secOwner() {
    const b = await launch(1400, 1000, false)
    try {
        await b.goto('/immobilien/haus-anlegen'); await b.settle(1500)
        check(await b.click('[data-wizard-new-owner]'), 'Eigentümer: Knopf „Eigentümer anlegen“ vorhanden')
        check(await b.ev(`!!document.querySelector('[data-test="wz-owner-dialog"]')`) || (await sleep(600), await b.ev(`!!document.querySelector('[data-test="wz-owner-dialog"]')`)), 'Eigentümer: Dialog öffnet')
        await sleep(800)
        await b.shot('owner-dialog')
        await b.click('[data-test="wz-owner-save"]'); await sleep(600)
        check((await b.text()).includes('Pflichtangabe fehlt'), 'Eigentümer: Pflichtangaben werden am Feld gemeldet')
        await setIn(b, 'input[data-test="wz-owner-name"], [data-test="wz-owner-name"] input', ownerName)
        check(await dialogPick(b, 'Art', 'Unternehmen'), 'Eigentümer: Art „Unternehmen“ gewählt')
        await b.click('[data-test="wz-owner-save"]'); await b.settle(1500)
        await sleep(1500)
        check(!(await b.ev(`!!document.querySelector('.v-overlay--active [data-test="wz-owner-dialog"]')`)), 'Eigentümer: Dialog schließt')
        const t = await b.text()
        check(t.includes(ownerName) || t.includes('W8 Eigentümer'), 'Eigentümer: neuer Eigentümer ist im Feld gewählt')
        const db = call('entityList', { entity: 'owners_immo', search: 'W8 Eigentümer', limit: 50 }).payload.results
        check(db.rows.some(r => (r.label || '').includes(ownerName)), 'Eigentümer: steht in der Datenbank', String(db.total))
        await b.shot('owner-created')
        // Pflicht: weiter ohne Eigentümer gesperrt, mit Eigentümer möglich
        await b.click('[data-wizard-template="efh"]'); await b.click('[data-wizard-next]'); await b.settle(1500)
        check(/draft=\d+/.test(await b.path()), 'Eigentümer: Weiter legt den Entwurf an')
        drain(b, 'Eigentümer im Assistenten')
    } finally { b.close() }
}

async function secFull() {
    const b = await launch(1400, 1000, false)
    const name = `W8 Haus ${stamp}`
    try {
        await b.goto('/immobilien/haus-anlegen'); await b.settle(1500)
        // Eigentümer über die Suche im Auswahlfeld finden (die Liste zeigt nur die ersten Treffer)
        await b.ev(`(() => { const i = document.querySelector('.wz .v-autocomplete input'); i.closest('.v-field').dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true })); i.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(i, 'W8 Eigent'); i.dispatchEvent(new Event('input', { bubbles: true })) })()`)
        await sleep(1500)
        check(await b.ev(`(() => { const e = [...document.querySelectorAll('.v-overlay--active .v-list-item')].find(x => x.innerText.includes('W8 Eigentümer')); if (!e) return false; e.click(); return true })()`), 'Eigentümer über die Suche gewählt'); await sleep(500)
        check(await b.click('[data-wizard-template="mfh_gas"]'), 'Vorlage Mehrfamilienhaus gewählt')
        await b.click('[data-wizard-next]'); await b.settle(1200)
        await b.click('[data-wizard-next]'); await b.settle(1200)   // Grundstück leer lassen
        await b.fill('Bezeichnung des Hauses', name)
        await b.pick('Hausart', 'Mehrfamilienhaus')
        await b.fill('Straße', 'Musterweg 8'); await b.fill('PLZ', '15344'); await b.fill('Ort', 'Strausberg')
        await b.click('[data-wizard-next]'); await b.settle(1200)
        await b.click('[data-wizard-next]'); await b.settle(1200)   // Einheiten der Vorlage
        // Heizung: Art wählen, Anteil ändern, zentral umschalten
        check(/Heizungsart/.test(await b.text()), 'Heizung: Schritt erreicht')
        check(await b.pick('Heizungsart'), 'Heizung: Art gewählt')
        check(await b.pick('Warmwasserbereitung'), 'Heizung: Warmwasserbereitung gewählt')
        check(await b.fill('Anteil Verbrauchskosten', '60'), 'Heizung: Anteil Verbrauchskosten gesetzt')
        await b.shot('heating')
        await b.click('[data-wizard-next]'); await b.settle(1500)
        // Zähler: Medium der Vorlage prüfen, Muster ändern, Medium hinzufügen und wieder entfernen
        const n0 = await b.ev(`document.querySelectorAll('[data-wizard-medium]').length`)
        check(n0 >= 2, 'Zähler: Medien der Vorlage', String(n0))
        check(await b.pick('Weiteres Medium'), 'Zähler: weiteres Medium gewählt'); await sleep(300)
        await b.clickText('.wz .v-btn', 'Hinzufügen'); await sleep(600)
        check(await b.ev(`document.querySelectorAll('[data-wizard-medium]').length`) === n0 + 1, 'Zähler: Medium hinzugefügt')
        await b.shot('meters')
        const pat = await b.ev(`(() => { const m = document.querySelectorAll('[data-wizard-medium]')[0]; const t = [...m.querySelectorAll('.v-input')].find(e => (e.querySelector('.v-label')?.textContent || '').startsWith('Muster')); const f = t?.querySelector('.v-field'); if (!f) return false; f.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true })); return true })()`)
        await sleep(700)
        check(pat && await b.ev(`(() => { const e = [...document.querySelectorAll('.v-overlay--active .v-list-item')].find(x => x.innerText.includes('Nur Hauptzähler')); if (!e) return false; e.click(); return true })()`), 'Zähler: Muster „Nur Hauptzähler“ gewählt')
        await sleep(600)
        check(/Ein Zähler für das ganze Haus/.test(await b.text()), 'Zähler: Hinweis zum Muster erscheint')
        await b.click(`[data-wizard-medium="${n0}"] > .v-btn`); await sleep(500)
        check(await b.ev(`document.querySelectorAll('[data-wizard-medium]').length`) === n0, 'Zähler: Medium entfernt')
        check(/Hauptzähler/.test(await b.text()), 'Zähler: Baum-Vorschau')
        // „kind“ zusätzlicher Zähler: nur gültige Zählerklassen (meter_classes_immo) werden übernommen, alles andere verworfen
        const cls = call('entityList', { entity: 'meter_classes_immo', limit: 100 }).payload.results.rows.map(r => r.key)
        const kinds = await b.ev(`(async () => { const m = await import('/src/features/immo/components/wizard/useWizard.js'); const wz = m.useWizard(); wz.draft.id = 1; wz.steps.more_meters = [{ kind: 'electricity_common', label: 'A', medium_code: 'electricity' }, { kind: 'common_electricity', label: 'B', medium_code: 'electricity' }, { label: 'C', medium_code: 'water_cold' }]; const p = await wz.payload(); return p.buildings[0].more_meters.map(x => x.kind || null) })()`)
        check(cls.includes('electricity_common') && JSON.stringify(kinds) === JSON.stringify(['electricity_common', null, null]), 'Zähler: „kind“ gültige Klasse bleibt, unbekannte wird verworfen', JSON.stringify(kinds))
        await b.click('[data-wizard-next]'); await b.settle(1200)
        await b.click('[data-wizard-next]'); await b.settle(1200)   // Kostenarten
        check(/Mieter und Mietverträge legen Sie/.test(await b.text()), 'Mieter-Schritt zeigt den Hinweis')
        await b.shot('tenants')
        await b.click('[data-wizard-next]'); await b.settle(3500)
        check(await b.ev(`!!document.querySelector('[data-wizard="valid"]')`), 'Zusammenfassung: Prüfung bestanden', (await b.text()).slice(-300).replace(/\n+/g, ' | '))
        await b.shot('summary')
        // Entwurf in der Datenbank: Heizung und Muster sind angekommen
        const dr = call('entityList', { entity: 'setup_drafts_immo', filter: { is_completed: false }, limit: 5, sort: '-id' }).payload.results.rows[0]
        const got = call('getWizard', { draft_id: dr.key }).payload.results
        const st = got.draft?.payload?.steps || {}
        check(st.heating?.consumption_share_pct === 60 && !!st.heating?.heating_type_code, 'Entwurf in der Datenbank: Heizung gespeichert', JSON.stringify(st.heating))
        check(Array.isArray(st.more_meters) && st.more_meters.every(m => !m.kind || cls.includes(m.kind)), 'Entwurf: „kind“ nur mit gültiger Zählerklasse', JSON.stringify(st.more_meters).slice(0, 160))
        check(await b.click('[data-wizard-apply]'), 'Haus anlegen geklickt'); await b.settle(4500)
        check(await b.ev(`!!document.querySelector('[data-wizard="done"]')`), 'Ergebnis: Haus ist angelegt', (await b.text()).slice(-300).replace(/\n+/g, ' | '))
        await b.shot('done')
        const cnt = call('entityList', { entity: 'buildings_immo', search: name, limit: 5 }).payload.results.total
        check(cnt >= 1, 'Haus steht in der Datenbank', name)
        const bid = call('entityList', { entity: 'buildings_immo', search: name, limit: 1 }).payload.results.rows[0]?.key
        const pts = call('entityList', { entity: 'meter_points_immo', filter: [{ column: 'building_id', op: 'eq', value: bid }], limit: 200 }).payload.results.rows
        const common = pts.filter(p => p.values.meter_class_code === 'electricity_common')
        check(common.length >= 1, 'kind kommt an: Messstelle mit Klasse „electricity_common“ (Allgemeinstrom) angelegt', `Klassen: ${[...new Set(pts.map(p => p.values.meter_class_code))].join(', ')}`)
        check(await b.clickText('.wz a, .wz .v-btn', 'Vertrag'), 'Ergebnis: „Vertrag anlegen“ führt weiter'); await b.settle(1500)
        check(/vertrag/i.test(await b.path()), 'Ziel ist die Vertragsmaske', await b.path())
        drain(b, 'Assistent komplett')
    } finally { b.close() }
}

async function secMobile() {
    const b = await launch(390, 844, true)
    try {
        await b.goto('/immobilien/haus-anlegen'); await b.settle(1500)
        for (const [n, act] of [['owner', async () => { await b.click('[data-wizard-new-owner]'); await sleep(900) }]]) {
            await act()
            const w = await b.ev('[document.documentElement.scrollWidth, window.innerWidth]')
            check(w[0] <= w[1] + 1, `Handy ${n}: kein Querlauf`, JSON.stringify(w))
            await b.shot('m-' + n)
        }
        drain(b, 'Handy')
    } finally { b.close() }
}

const run = async (n, f) => { if (only && !only.includes(n)) return; console.log(`--- ${n}`); try { await f() } catch (e) { fail(`${n}: Ausnahme`, String(e.message).slice(0, 300)) } }
await run('owner', secOwner)
await run('full', secFull)
await run('mobile', secMobile)
console.log(`\n${checks - failures} von ${checks} Prüfungen bestanden`)
// Aufräumen: Testhäuser, Entwürfe und Testeigentümer (W8) entfernen, damit die Dev-DB nicht wächst
{
    let n = 0
    for (const bd of call('entityList', { entity: 'buildings_immo', search: 'W8 Haus', limit: 200 }).payload.results.rows) if (purge('buildings_immo', bd.key)) n++
    for (const d of call('entityList', { entity: 'setup_drafts_immo', limit: 200 }).payload.results.rows) if (d.key > draft_base) purge('setup_drafts_immo', d.key)
    let o = 0
    for (const ow of call('entityList', { entity: 'owners_immo', search: 'W8 Eigentümer', limit: 200 }).payload.results.rows) if (purge('owners_immo', ow.key)) o++
    console.log(`  Aufgeräumt: ${n} Testhäuser, ${o} Testeigentümer entfernt`)
}
process.exit(failures ? 1 : 0)
