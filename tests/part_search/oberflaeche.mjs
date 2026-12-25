// tests/part_search/oberflaeche.mjs
//
// Oberfläche der Online-Teilesuche ohne Browser: die echten Composables und die Skripte der .vue-Dateien (Suchkarte,
// Bestellkorb, Übernehmen-Dialog) laufen in Node; Server (axios), Erweiterung, Rückfragen und Sitzung sind Attrappen.
// Geprüft werden Sitzungswechsel, Gründe der zweiten Stufe, Empfehlung, Rundung und Preisvergleich, Bestellvorgang
// (Rückfragen, Sperre), Hinweise, Fehlertexte, Knöpfe und Sprachdateien.
//
// Aufruf: node tests/part_search/oberflaeche.mjs      (PART_SEARCH_UI_DIR=<Kopie von src/features/part-search/>; optional: psql gegen ap_dev für den Rundungsvergleich mit der Datenbank)

import fs from 'fs'
import cp from 'child_process'
import assert from 'assert/strict'
import { createRequire } from 'module'
import { fileURLToPath, pathToFileURL } from 'url'

const ROOT = fileURLToPath(new URL('../../', import.meta.url))
const require = createRequire(ROOT + 'package.json')
// PART_SEARCH_UI_DIR: eine Kopie des Ordners (für Proben mit absichtlich verschlechtertem Code); sie braucht node_modules in einem Elternordner
const FEATURE = process.env.PART_SEARCH_UI_DIR || ROOT + 'src/features/part-search/'
const sfc = require('@vue/compiler-sfc')

const posted = []
globalThis.window = { addEventListener() {}, removeEventListener() {}, postMessage: m => posted.push(m), location: { origin: 'http://test' } }
const Vue = await import('vue')
const axios = (await import('axios')).default
const U = await import(FEATURE + 'composables/usePartSearch.js')
// Fassungen der Erweiterung für die Attrappe: die Mindestversion der Oberfläche und die Fassung unmittelbar davor
// (letzte Stelle über null um eins kleiner, dahinter 999) — so folgt der Test jeder Anhebung von EXTENSION_MIN
const VERSION_NOW = U.EXTENSION_MIN
const VERSION_OLD = (() => {
    const parts = VERSION_NOW.split('.').map(Number)
    const at = parts.findLastIndex(part => part > 0)
    return parts.map((part, i) => (i < at ? part : i === at ? part - 1 : 999)).join('.')
})()
const B = await import(FEATURE + 'composables/usePartSearchBasket.js')
const N = await import(ROOT + 'src/core/utils/numberFormat.js')

let ok = 0
let bad = 0
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
const tick = async (n = 3) => { for (let i = 0; i < n; i++) await Vue.nextTick() }
async function t(name, fn) {
    try {
        await fn()
        ok++
    } catch (e) {
        bad++
        console.log('FEHLER', name, '\n   ', String(e.message).split('\n').slice(0, 4).join('\n    '))
    }
}
const clone = o => JSON.parse(JSON.stringify(o))

// ── Attrappe des Servers ──
const server = { basket: null, calls: [], failLoad: null, orderFail: false, holdLoad: null, holdOrder: null, lastRevert: null }
axios.post = async (url, body) => {
    const { action, ...data } = body
    server.calls.push({ action, data: clone(data), client: session.client })
    const answer = payload => ({ data: { success: true, payload } })
    if (action === 'getPartSearchBasket') {
        if (server.failLoad) throw server.failLoad
        const snapshot = clone(server.basket)
        if (server.holdLoad) await server.holdLoad
        return answer({ basket: snapshot })
    }
    if (action === 'orderPartSearchBasket') {
        if (server.holdOrder) await server.holdOrder
        if (server.orderFail) return { data: { success: false, text: 'X', payload: { message: 'DB sagt nein' } } }
        for (const s of server.basket.suppliers) s.lines = s.lines.filter(l => !data.ids.includes(l.id))
        server.basket.suppliers = server.basket.suppliers.filter(s => s.lines.length)
        return answer({ basket: clone(server.basket), result: { id: 5, ordnumber: 'B1' } })
    }
    if (action === 'revertPartSearchBasket') return answer({ basket: clone(server.basket), result: server.lastRevert || { lines: 2 } })
    return answer({ basket: clone(server.basket), result: {} })
}
const L = (id, number, qty, extra = {}) => ({ id, number, brand: '', qty, price: 10, total: 10 * qty, alternatives: [], suggest: null, ...extra })
const S = (key, lines, extra = {}) => ({ key, name: key === 's1' ? 'Hart' : 'Laden', source_id: Number(key.slice(1)), vendor_id: 7, url: 'https://hart.example/', missing: 0, min_order: 0, total: 0, short: 0, late: 0, move_all: null, lines, ...extra })
const BASKET = suppliers => ({ calendar: { today: '2026-12-28', workdays: ['2026-12-28', '2026-12-29', '2026-12-30', '2027-01-04'] }, count: 0, suppliers, ordered: [] })

const session = Vue.reactive({ user: 'anna', client: '10' })
B.bindPartSearchSession(session)
const oserp = { checkPermission: () => true, session, getConfigValue: (key, fallback) => fallback, setConfigValue() {} }

function resetAll(suppliers = []) {
    B.resetPartSearchState()
    server.basket = BASKET(clone(suppliers))
    server.calls = []
    server.failLoad = null
    server.orderFail = false
    server.holdLoad = null
    server.holdOrder = null
    server.lastRevert = null
    Object.assign(U.extension, { ready: true, search: true, cart: true, version: VERSION_NOW })
    B.basket.value = clone(server.basket)
}

// Beobachter der bisher gebauten Ansichten (sie hören weiter auf die Sitzung): stopAllViews beendet sie
const watchers = []
const stopAllViews = () => watchers.splice(0).forEach(stop => stop())

// ── Skript einer .vue-Datei laden ──
function component(file, { provide = {}, expose = [], props = {} } = {}) {
    const source = fs.readFileSync(FEATURE + 'components/' + file, 'utf8')
    const body = source.match(/<script setup>([\s\S]*?)<\/script>/)[1]
    const hooks = { mounted: [], unmount: [] }
    const emitted = []
    const real = { ...Vue, watch: (...args) => { const stop = Vue.watch(...args); watchers.push(stop); return stop }, onMounted: f => hooks.mounted.push(f), onBeforeUnmount: f => hooks.unmount.push(f), defineAsyncComponent: () => null }
    const modules = (spec) => {
        if (spec === 'vue') return real
        if (spec.endsWith('usePartSearch.js')) return U
        if (spec.endsWith('usePartSearchBasket.js')) return B
        if (spec.endsWith('numberFormat.js')) return N
        if (spec === 'axios') return { default: axios }
        return {}
    }
    const bindings = {}
    let code = body.replace(/^import\s+([\s\S]*?)\s+from\s+'([^']+)'\n/gm, (all, what, spec) => {
        const mod = modules(spec)
        const named = what.match(/\{([\s\S]*)\}/)
        const rest = what.replace(/\{[\s\S]*\}/, '').replace(',', '').trim()
        if (rest.startsWith('* as ')) bindings[rest.slice(5)] = () => (provide[rest.slice(5)] ?? mod)
        else if (rest) bindings[rest] = () => (spec === 'axios' ? axios : provide[rest] ?? null)
        for (const part of (named ? named[1].split(',') : []).map(x => x.trim()).filter(Boolean)) {
            const [name, local = name] = part.split(/\s+as\s+/)
            bindings[local] = () => (local in provide ? provide[local] : mod[name])
        }
        return ''
    })
    const values = {}
    for (const [name, get] of Object.entries(bindings)) values[name] = get()
    const names = Object.keys(values)
    const returned = expose.map(n => `${n}: (() => { try { return ${n} } catch { return undefined } })()`).join(',\n')
    const run = new Function('values', '__props', 'emitted', `
const { ${names.join(', ')} } = values
const defineProps = () => __props
const defineEmits = () => (...args) => emitted.push(args)
${code}
return { ${returned} }`)
    const exposed = run(values, Vue.reactive(props), emitted)
    return { ...exposed, hooks, emitted, source }
}

const i18n = (extra = {}) => ({
    useI18n: () => ({ t: (key, params, count) => key + (params && typeof params === 'object' ? JSON.stringify(params) : '') + (count !== undefined ? `#${count}` : ''), locale: Vue.ref('de'), te: () => true }),
    oserpStore: () => oserp,
    formatNumber: (v, l, d) => N.formatNumber(v, l, d),
    entityRoute: () => null,
    ...extra,
})

// ── Bestellkorb-Ansicht mit steuerbarem Portal-Lauf ──
const BASKET_EXPOSE = ['order', 'states', 'notices', 'error', 'loadError', 'run', 'busy', 'locked', 'shownNotices', 'load', 'priceDiff', 'diffText', 'moveToText', 'moveAllInfo', 'moveAllPrice', 'extensionOld', 'orderConcerns', 'cancelRun', 'changeLine', 'revert', 'removeLine']
function mkBasket({ answers = [], cart } = {}) {
    const calls = { questions: [], cart: [], cancel: 0, toasts: [] }
    const queue = [...answers]
    const alerts = { question: async (text, title, yes, no, keep) => { calls.questions.push({ text, title, yes, keep }); return { isConfirmed: queue.length ? queue.shift() : true } } }
    const toasts = { info: m => calls.toasts.push(m), success: m => calls.toasts.push(m), error: m => calls.toasts.push(m) }
    const fillCartInBrowser = (job, onProgress) => {
        calls.cart.push(clone(job))
        let finish
        const promise = new Promise((resolve, reject) => { finish = { resolve, reject } })
        const control = { job, onProgress, ...finish, cancelled: false }
        Promise.resolve().then(() => cart?.(control))
        return { promise, cancel() { calls.cancel++; control.cancelled = true; control.onCancel?.() } }
    }
    const c = component('part-search-basket.vue', { provide: { ...i18n(), alerts, toasts, fillCartInBrowser }, expose: BASKET_EXPOSE })
    return { c, calls }
}
const done = (control, lines) => control.resolve({ ok: true, status: 'ok', lines })

// ── Suchkarte ──
const CARD_EXPOSE = ['search', 'stop', 'more', 'qty', 'offers', 'sources', 'rows', 'recommendedKey', 'onEvent', 'complete', 'running', 'why', 'whyText', 'error', 'started', 'reset', 'asked', 'aiPossible', 'webPossible', 'query', 'offer', 'taken', 'basketWarning', 'queryText', 'placeInBasket']
function mkCard(plan) {
    const stream = (params, cb, signal) => new Promise((resolve, reject) => plan(params, cb, signal, resolve, reject))
    return component('part-search.section.card.vue', {
        provide: { ...i18n(), partSearchStream: stream, searchInBrowser: () => ({ promise: new Promise(() => {}), cancel() {} }), alerts: {}, axios: { post: async () => ({}) } },
        props: { carId: null, taxzoneId: null, transdate: '', reqdate: '' },
        expose: CARD_EXPOSE,
    })
}
const T = (arrival, qty, more) => ({ arrival, qty, more })
const GOOD = () => [T('2026-12-29', 20)]

// ── Übernehmen-Dialog ──
function mkDialog(offer, qty = 1, markup = null) {
    const calls = []
    const c = component('part-search-take.dialog.vue', {
        provide: { ...i18n(), partSearchCall: async (action, data) => { calls.push([action, data]); return { article: { id: 1 } } } },
        props: { offer, markup, taxzoneId: 1, transdate: '', needed: null, qty, source: null, otherNumber: false, searched: '' },
        expose: ['form', 'valid', 'take', 'recost', 'editCost', 'editSellprice', 'chooseMarkup', 'stand', 'costValue', 'saving'],
    })
    return { c, calls }
}
const offer = o => ({ number: 'W 712', description: 'Ölfilter', price: 10, shipping: 5, available: true, tiers: [], ...o })

// ═════════════════ P1: Sitzung ═════════════════

await t('P1 Wechsel der Firma verwirft Korb, Vermerke und Hinweise', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 2)
    B.portalHints.value = [{ key: 1, group: 'x', kind: 'remove', number: 'A', qty: 1, name: 'Hart', url: '' }]
    const epoch = B.partSearchEpoch.value
    session.client = '11'
    assert.equal(B.basket.value, null)
    assert.deepEqual(Object.keys(B.portalStates), [])
    assert.deepEqual(B.portalHints.value, [])
    assert.ok(B.partSearchEpoch.value > epoch)
    session.client = '10'
})

await t('P1 gleiche Zeile in der neuen Firma: kein übernommener Vermerk, kein Hinweis', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 2)
    session.client = '11'
    server.basket = BASKET([S('s1', [L(10, 'W 712', 2)])])
    await B.loadBasket()
    assert.equal(B.portalStates[10], undefined)
    assert.deepEqual(B.portalHints.value, [])
    session.client = '10'
})

await t('P1 Abmelden und Wiederanmelden desselben Benutzers verwirft ebenfalls', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 2)
    session.user = ''
    session.client = ''
    assert.equal(B.basket.value, null)
    session.user = 'anna'
    session.client = '10'
    assert.deepEqual(Object.keys(B.portalStates), [])
})

await t('P1 Benutzerwechsel in derselben Firma verwirft', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    B.portalHints.value = [{ key: 1, group: 'x', kind: 'remove', number: 'A', qty: 1, name: 'Hart', url: '' }]
    session.user = 'bernd'
    assert.deepEqual(B.portalHints.value, [])
    session.user = 'anna'
})

await t('P1 Gegenfall: gleiche Sitzung behält Korb und Vermerke', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 2)
    await B.loadBasket()
    assert.equal(B.portalStates[10].status, 'added')
    assert.ok(B.basket.value)
})

await t('P1 eine Antwort der alten Firma, die erst nach dem Wechsel eintrifft, wird verworfen', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    let release
    server.holdLoad = new Promise(resolve => { release = resolve })
    const pending = B.loadBasket()
    await sleep(5)
    session.client = '11'
    server.holdLoad = null
    release()
    await pending
    assert.equal(B.basket.value, null)
    assert.equal(B.basketLoading.value, false)
    session.client = '10'
})

await t('P1 Aktion der alten Firma, die nach dem Wechsel antwortet, setzt nichts und meldet nichts', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const pending = B.orderBasket([10])
    session.client = '11'
    await assert.rejects(pending, e => e instanceof U.PartSearchSessionChanged && U.partSearchErrorText(e, k => k) === '')
    assert.equal(B.basket.value, null)
    session.client = '10'
})

await t('P1 ein laufender Lauf im Portal wird beim Wechsel abgebrochen, danach wird nichts bestellt', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const { c, calls } = mkBasket({ cart: control => { control.onCancel = () => control.resolve({ ok: false, status: 'cancelled', lines: [{ id: 10, status: 'added' }] }) } })
    const order = c.order(B.basket.value.suppliers[0])
    await sleep(20)
    assert.equal(calls.cart.length, 1)
    session.client = '11'
    await tick()
    await order
    assert.equal(calls.cancel, 1)
    assert.equal(server.calls.filter(x => x.action === 'orderPartSearchBasket').length, 0)
    assert.equal(B.portalActive.value, false)
    assert.equal(B.orderActive.value, false)
    assert.deepEqual(Object.keys(B.portalStates), [])
    assert.deepEqual(c.notices.value, [])
    session.client = '10'
})

await t('P1 Rückfrage offen, Firma wechselt: Bestätigung legt nichts mehr ein und bestellt nichts', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)], { missing: 5, min_order: 50 })])
    let cartCalls = 0
    const alerts = { question: async () => { session.client = '11'; return { isConfirmed: true } } }
    const fillCartInBrowser = job => {
        cartCalls++
        return { promise: Promise.resolve({ ok: true, status: 'ok', lines: job.lines.map(line => ({ id: line.id, status: 'added' })) }), cancel() {} }
    }
    const own = component('part-search-basket.vue', { provide: { ...i18n(), alerts, toasts: { info() {}, success() {}, error() {} }, fillCartInBrowser }, expose: BASKET_EXPOSE })
    await own.order(B.basket.value.suppliers[0])
    assert.equal(cartCalls, 0)
    assert.equal(server.calls.filter(x => x.action === 'orderPartSearchBasket').length, 0)
    assert.equal(B.orderActive.value, false)
    session.client = '10'
})

await t('P1 Suchkarte: Suche, Treffer und Auswahl gehören nicht in die andere Firma', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const card = mkCard((params, cb, signal, resolve) => {
        cb({ type: 'start', is_number: true, markup: 25, own: [], sources: [{ id: 1, stage: 1, priority: 1, name: 'Hart' }] })
        cb({ type: 'source', id: 1, status: 'ok', offers: [{ number: 'W 712', exact: true, price: 5, available: true, tiers: GOOD() }] })
        cb({ type: 'done', hit: true, ai_possible: true, web_possible: true, pending: null })
        resolve()
    })
    card.query.value = 'W 712'
    await card.search()
    assert.equal(card.rows.value.length, 1)
    card.offer.value = card.rows.value[0]
    card.taken.add('x')
    session.client = '11'
    await tick()
    assert.equal(card.rows.value.length, 0)
    assert.equal(card.offer.value, null)
    assert.equal(card.taken.size, 0)
    assert.equal(card.started.value, false)
    assert.equal(card.aiPossible.value, false)
    assert.equal(card.query.value, '')
    session.client = '10'
})

// ═════════════════ P2 und (a): zweite Stufe ═════════════════

const stageEvent = { type: 'stage', stage: 'web', sources: [{ id: 3, stage: 2, name: 'eBay', priority: 1 }] }
const goodStage1 = (cb, hit = true) => {
    cb({ type: 'start', is_number: true, markup: null, own: [], sources: [{ id: 1, stage: 1, priority: 1, name: 'Hart' }] })
    cb({ type: 'source', id: 1, status: 'ok', offers: [{ number: 'W 712', exact: true, price: 5, available: true, tiers: GOOD() }] })
    cb({ type: 'done', hit, ai_possible: true, web_possible: true, pending: null })
}

await t('P2 vom Benutzer gewählte Stufe nennt keinen Grund', async () => {
    resetAll([])
    const card = mkCard((params, cb, signal, resolve) => {
        if (!params.from) goodStage1(cb)
        else { cb(stageEvent); cb({ type: 'source', id: 3, status: 'ok', offers: [] }); cb({ type: 'done', hit: true, ai_possible: true, web_possible: false, pending: null }) }
        resolve()
    })
    card.query.value = 'W 712'
    await card.search()
    await card.more('web')
    assert.equal(card.why.value, null)
    assert.equal(card.whyText.value, '')
    await card.more('ai')
    assert.equal(card.whyText.value, '')
})

await t('P2 Gegenfall: geht die Suche von selbst weiter, steht der Grund da', async () => {
    resetAll([])
    const card = mkCard((params, cb, signal, resolve) => {
        if (!params.from) {
            cb({ type: 'start', is_number: true, markup: null, own: [], sources: [{ id: 1, stage: 1, priority: 1, name: 'Hart' }] })
            cb({ type: 'source', id: 1, status: 'ok', offers: [] })
            cb({ type: 'done', hit: false, ai_possible: true, web_possible: true, pending: 'web' })
        } else { cb(stageEvent); cb({ type: 'source', id: 3, status: 'ok', offers: [] }); cb({ type: 'done', hit: false, ai_possible: true, web_possible: false, pending: null }) }
        resolve()
    })
    card.query.value = 'W 712'
    await card.search()
    await sleep(10)
    assert.equal(card.why.value.kind, 'none')
    assert.match(card.whyText.value, /stageWhy\.none/)
})

await t('P2 Gegenfall: Grund bleibt bei einer späteren manuellen Stufe stehen', async () => {
    resetAll([])
    const card = mkCard((params, cb, signal, resolve) => {
        if (!params.from) {
            cb({ type: 'start', is_number: true, markup: null, own: [], sources: [{ id: 1, stage: 1, priority: 1, name: 'Hart' }] })
            cb({ type: 'source', id: 1, status: 'ok', offers: [] })
            cb({ type: 'done', hit: false, ai_possible: true, web_possible: true, pending: 'web' })
        } else if (params.from === 'web') { cb(stageEvent); cb({ type: 'source', id: 3, status: 'ok', offers: [] }); cb({ type: 'done', hit: false, ai_possible: true, web_possible: false, pending: null }) }
        else { cb({ type: 'stage', stage: 'ai', sources: [{ id: 'ai', stage: 3, name: 'Claude' }] }); cb({ type: 'source', id: 'ai', status: 'ok', offers: [] }); cb({ type: 'done', hit: false, ai_possible: false, web_possible: false, pending: null }) }
        resolve()
    })
    card.query.value = 'W 712'
    await card.search()
    await sleep(10)
    const first = card.why.value
    await card.more('ai')
    assert.equal(card.why.value, first)
})

await t('(a) abgebrochene Suche, danach von Hand die nächste Stufe: keine Empfehlung', async () => {
    resetAll([])
    let started = null
    const card = mkCard((params, cb, signal, resolve) => {
        if (!params.from) {
            goodStage1(cb)
            // der Strom bleibt offen, bis der Benutzer abbricht
            started = true
            signal.addEventListener('abort', () => { const e = new Error('abgebrochen'); e.name = 'AbortError'; resolve() })
        } else { cb(stageEvent); cb({ type: 'source', id: 3, status: 'ok', offers: [] }); cb({ type: 'done', hit: true, ai_possible: true, web_possible: false, pending: null }); resolve() }
    })
    card.query.value = 'W 712'
    const search = card.search()
    await sleep(10)
    assert.ok(started)
    assert.equal(card.running.value, true)
    card.stop()
    await search
    await card.more('web')
    assert.equal(card.complete.value, false)
    assert.equal(card.recommendedKey.value, null)
})

await t('(a) Verbindungsfehler der ersten Stufe, danach von Hand die nächste: keine Empfehlung', async () => {
    resetAll([])
    const card = mkCard((params, cb, signal, resolve, reject) => {
        if (!params.from) { goodStage1(cb); reject(Object.assign(new Error('Network Error'), { code: 'ERR_NETWORK' })) }
        else { cb(stageEvent); cb({ type: 'source', id: 3, status: 'ok', offers: [] }); cb({ type: 'done', hit: true, ai_possible: true, web_possible: false, pending: null }); resolve() }
    })
    card.query.value = 'W 712'
    await card.search()
    assert.ok(card.error.value)
    await card.more('web')
    assert.equal(card.error.value, '')
    assert.equal(card.complete.value, false)
    assert.equal(card.recommendedKey.value, null)
})

await t('(a) Gegenfall: vollständige Suche empfiehlt, auch nach einer von Hand gewählten Stufe', async () => {
    resetAll([S('s1', [])])
    const card = mkCard((params, cb, signal, resolve) => {
        if (!params.from) goodStage1(cb)
        else { cb(stageEvent); cb({ type: 'source', id: 3, status: 'ok', offers: [] }); cb({ type: 'done', hit: true, ai_possible: true, web_possible: false, pending: null }) }
        resolve()
    })
    card.query.value = 'W 712'
    await card.search()
    assert.equal(card.complete.value, true)
    assert.ok(card.recommendedKey.value)
    await card.more('web')
    assert.equal(card.complete.value, true)
    assert.ok(card.recommendedKey.value)
})

await t('(a) Gegenfall: eine neue Suche nach dem Abbruch empfiehlt wieder', async () => {
    resetAll([S('s1', [])])
    let first = true
    const card = mkCard((params, cb, signal, resolve) => {
        goodStage1(cb)
        if (first) { first = false; signal.addEventListener('abort', () => resolve()) } else resolve()
    })
    card.query.value = 'W 712'
    const run = card.search()
    await sleep(10)
    card.stop()
    await run
    assert.equal(card.recommendedKey.value, null)
    await card.search()
    assert.ok(card.recommendedKey.value)
})

// ═════════════════ P3: Rundung und Preisvergleich ═════════════════

await t('P3 roundTo rundet wie die Datenbank (kaufmännisch, ohne Gleitkommarauschen)', () => {
    assert.equal(B.roundCent(2.675), 2.68)
    assert.equal(B.roundCent(1.005), 1.01)
    assert.equal(B.roundCent(-2.675), -2.68)
    assert.equal(B.roundCent(35.00001), 35)
    assert.equal(B.roundCent(0.004), 0)
    assert.equal(B.roundFine(11.666666666), 11.66667)
    assert.equal(B.roundFine(0.000004), 0)
    assert.equal(B.roundCent(null), 0)
})

await t('P3 gleiches Angebot (10 € + 5 € Versand, Menge 3): Übernahme und Alternative sind gleich teuer', async () => {
    resetAll([])
    const { c } = mkDialog(offer(), 3)
    assert.equal(c.form.cost, '11,67')
    assert.equal(c.costValue(), 11.66667)
    const card = mkCard(() => {})
    const alternative = card.offers
    card.offers.value = [{ key: 'a', sourceId: 2, supplier: 'Laden', number: 'W 712', price: 10, shipping: 5, available: true, tiers: [] }]
    const alt = component('part-search.section.card.vue', { provide: { ...i18n(), partSearchStream() {}, searchInBrowser() {}, alerts: {}, axios: { post: async () => ({}) } }, props: { carId: null, taxzoneId: null, transdate: '', reqdate: '' }, expose: ['alternativesFor', 'offers'] })
    alt.offers.value = [{ key: 'a', sourceId: 2, supplier: 'Laden', number: 'W 712', price: 10, shipping: 5, available: true, tiers: [] }]
    const alternatives = alt.alternativesFor({ number: 'W 712', sourceId: 1 }, 3)
    assert.equal(alternatives[0].price, c.costValue())
    resetAll([S('s1', [L(10, 'W 712', 3, { price: c.costValue(), total: B.roundCent(3 * c.costValue()) })])])
    const view = mkBasket().c
    const line = B.basket.value.suppliers[0].lines[0]
    assert.equal(view.priceDiff(line, alternatives[0]), null)
    assert.equal(view.diffText(line, alternatives[0]), '')
    assert.ok(alternative)
})

await t('P3 Zeile mit einem auf Cent gerundeten Preis (ältere Zeile) gegen feinen Preis: gleich', () => {
    resetAll([S('s1', [L(10, 'W 712', 3, { price: 11.67, total: 35.01 })])])
    const view = mkBasket().c
    assert.equal(view.priceDiff(B.basket.value.suppliers[0].lines[0], { price: 11.66667 }), null)
})

await t('P3 Gegenfälle: ein Cent Unterschied je Stück und große Mengen bleiben sichtbar', () => {
    resetAll([S('s1', [L(10, 'W 712', 1, { price: 10, total: 10 }), L(11, 'W 712', 100, { price: 10, total: 1000 })])])
    const view = mkBasket().c
    const [one, many] = B.basket.value.suppliers[0].lines
    assert.equal(view.priceDiff(one, { price: 10.01 }), 0.01)
    assert.equal(view.priceDiff(one, { price: 9.99 }), -0.01)
    assert.equal(view.priceDiff(many, { price: 10.004 }), 0.4)
    assert.equal(view.priceDiff(one, { price: 12 }), 2)
    assert.equal(view.priceDiff(one, { price: null }), null)
})

await t('P3 Kasten „ganzer Korb“: gleiche Angebote sind gleich teuer, echte Unterschiede nicht', () => {
    const line = (id, price, total, altPrice) => L(id, 'N' + id, 3, { price, total, alternatives: [{ index: 0, source_id: 2, supplier: 'Laden', price: altPrice, arrival: null }], suggest: 0 })
    resetAll([S('s1', [line(10, 11.66667, 35, 11.66667), line(11, 11.66667, 35, 11.66667)], { missing: 20, min_order: 100, move_all: { source_id: 2, supplier: 'Laden', count: 2, of: 2, total: 70, basket_total: 0, min_order: 0 } })])
    const view = mkBasket().c
    const s = B.basket.value.suppliers[0]
    assert.equal(view.moveAllInfo(s).diff, 0)
    assert.match(view.moveAllPrice(s), /moveAllPriceSame/)
    assert.match(view.moveAllPrice(s), /"there":"70,00"/)
    const s2 = clone(s)
    s2.move_all.total = 75
    s2.lines[0].alternatives[0].price = 12.5
    s2.lines[1].alternatives[0].price = 12.5
    const info = view.moveAllInfo(s2)
    assert.equal(info.diff, 5)
})

await t('P3 Kasten „ganzer Korb“ mit älterer Zeile (Cent-Preis): gleich teuer, beide Seiten zeigen dieselbe Zahl', () => {
    const line = L(10, 'N1', 3, { price: 11.67, total: 35.01, alternatives: [{ index: 0, source_id: 2, supplier: 'Laden', price: 11.66667, arrival: null }], suggest: 0 })
    resetAll([S('s1', [line], { missing: 20, min_order: 100, move_all: { source_id: 2, supplier: 'Laden', count: 1, of: 1, total: 35, basket_total: 0, min_order: 0 } })])
    const view = mkBasket().c
    const s = B.basket.value.suppliers[0]
    assert.equal(view.moveAllInfo(s).diff, 0)
    assert.equal(view.moveAllInfo(s).collect, false)
    assert.match(view.moveAllPrice(s), /moveAllPriceSame/)
    assert.match(view.moveAllPrice(s), /"there":"35,01","here":"35,01"/)
})

await t('P3 Summen gegen die Datenbank: Zeilensumme ROUND(qty × price, 2) und roundCent stimmen überein', async () => {
    const values = []
    let seed = 7
    const rnd = () => { seed = (seed * 1664525 + 1013904223) % 4294967296; return seed / 4294967296 }
    for (let i = 0; i < 400; i++) values.push([Math.round(rnd() * 400000) / 100000, [1, 2, 3, 5, 12, 100][Math.floor(rnd() * 6)] + (rnd() < 0.1 ? 0.5 : 0)])
    // genau halbe Cent
    for (const [price, qty] of [[2.675, 1], [1.005, 1], [0.125, 4], [0.0125, 10], [3.335, 3], [10.005, 1]]) values.push([price, qty])
    let rows = null
    try {
        const sql = `SELECT ${values.map(([p, q], i) => `${i} AS i, ROUND(${q}::numeric * ${p}::numeric, 2)`).join(' UNION ALL SELECT ')}`
        const out = cp.execFileSync('psql', ['-h', 'localhost', '-U', 'postgres', '-X', '-d', 'ap_dev', '-At', '-F', ',', '-c', sql], { encoding: 'utf8', timeout: 20_000 })
        rows = out.trim().split('\n').map(line => line.split(','))
    } catch {
        console.log('   (ohne Datenbank ap_dev: Rundungsvergleich mit der Datenbank übersprungen)')
        return
    }
    const diffs = rows.filter(([i, value]) => B.roundCent(values[i][1] * values[i][0]) !== Number(value))
    assert.equal(diffs.length, 0, `Abweichungen: ${diffs.slice(0, 3).map(([i, v]) => `${values[i]} -> DB ${v} / JS ${B.roundCent(values[i][1] * values[i][0])}`).join('; ')}`)
})

await t('P3 Übernehmen-Dialog: Stand des Korbs rechnet die Zeile wie die Datenbank (je Zeile auf Cent)', () => {
    resetAll([S('s1', [L(10, 'A 1', 1)], { total: 10, source_id: 1 })])
    const { c } = mkDialog(offer({ sourceId: 1 }), 3)
    // 3 × 11,66667 = 35,00001 -> 35,00; mit dem Cent-Preis wären es 35,01
    assert.match(c.stand.value.text, /"with":"45,00"/)
})

await t('P3 der Korb bekommt den feinen Preis, ein getippter Preis gilt wie getippt', async () => {
    resetAll([])
    const { c, calls } = mkDialog(offer(), 3)
    c.form.sellprice = '20'
    c.editSellprice()
    await c.take()
    assert.equal(calls[0][1].cost, 11.67)
    const emitted = c.costValue()
    assert.equal(emitted, 11.66667)
    c.form.cost = '9,5'
    c.editCost()
    assert.equal(c.costValue(), 9.5)
    c.form.cost = '11,67'
    assert.equal(c.costValue(), 11.67)
})

// ═════════════════ (c): von Hand getippter Verkaufspreis ═════════════════

await t('(c) Verkaufspreis von Hand getippt bleibt beim Ändern des Einstandspreises stehen', () => {
    resetAll([])
    const { c } = mkDialog(offer({ shipping: 0 }), 1, 20)
    assert.equal(c.form.sellprice, '12,00')
    c.form.sellprice = '15'
    c.editSellprice()
    c.form.cost = '9'
    c.editCost()
    assert.equal(c.form.sellprice, '15')
    assert.equal(c.form.markup, '66,7')
})

await t('(c) Verkaufspreis bleibt auch bei einer neuen Menge stehen', () => {
    resetAll([])
    const { c } = mkDialog(offer({ shipping: 0 }), 1, 20)
    c.form.sellprice = '15'
    c.editSellprice()
    c.form.qty = '2'
    c.recost()
    assert.equal(c.form.sellprice, '15')
})

await t('(c) Aufschlag ändern rechnet den Verkaufspreis wieder aus dem Einstandspreis', () => {
    resetAll([])
    const { c } = mkDialog(offer({ shipping: 0 }), 1, 20)
    c.form.sellprice = '15'
    c.editSellprice()
    c.form.markup = '50'
    c.chooseMarkup()
    assert.equal(c.form.sellprice, '15,00')
    c.form.cost = '20'
    c.editCost()
    assert.equal(c.form.sellprice, '30,00')
})

await t('(c) Verkaufspreis leeren: der nächste Einstandspreis rechnet wieder', () => {
    resetAll([])
    const { c } = mkDialog(offer({ shipping: 0 }), 1, 20)
    c.form.sellprice = '15'
    c.editSellprice()
    c.form.sellprice = ''
    c.editSellprice()
    c.form.cost = '10'
    c.editCost()
    // der Aufschlag folgte dem getippten Preis (50 %): nun gilt wieder Einstandspreis mal Aufschlag
    assert.equal(c.form.markup, '50')
    assert.equal(c.form.sellprice, '15,00')
    c.form.cost = '20'
    c.editCost()
    assert.equal(c.form.sellprice, '30,00')
})

await t('(c) Gegenfall: ohne getippten Verkaufspreis folgt er dem Einstandspreis', () => {
    resetAll([])
    const { c } = mkDialog(offer({ shipping: 0 }), 1, 20)
    c.form.cost = '20'
    c.editCost()
    assert.equal(c.form.sellprice, '24,00')
})

// ═════════════════ P4 und (b): Bestellen ═════════════════

const ORDERS = () => server.calls.filter(x => x.action === 'orderPartSearchBasket')

await t('P4 veraltete Erweiterung meldet cart: Hinweis im Korb mit eigenem Text', () => {
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    Object.assign(U.extension, { ready: true, cart: true, version: VERSION_OLD })
    const { c } = mkBasket()
    assert.equal(c.extensionOld.value, true)
    assert.match(c.source, /extensionOld \? 'PartSearch\.basket\.extensionOldHint'/)
    assert.match(c.source, /v-if="canOrder && s\.vendor_id && safeUrl\(s\.url\) && \(!extension\.cart \|\| extensionOld\)"/)
    Object.assign(U.extension, { version: VERSION_NOW })
    assert.equal(c.extensionOld.value, false)
    Object.assign(U.extension, { ready: false, cart: false, version: '' })
    assert.equal(c.extensionOld.value, false)
})

await t('P4 veraltete Erweiterung: höchstens eine Rückfrage, sie nennt alles, nichts wird im Portal eingelegt', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)], { missing: 20, min_order: 50, total: 10 })])
    Object.assign(U.extension, { ready: true, cart: true, version: VERSION_OLD })
    const { c, calls } = mkBasket()
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    assert.match(calls.questions[0].text, /askMin/)
    assert.match(calls.questions[0].text, /noExtensionOld/)
    assert.equal(calls.cart.length, 0)
    assert.equal(ORDERS().length, 1)
})

await t('P4 veraltete Erweiterung ohne weitere Auffälligkeit: eine Rückfrage mit dem Wort veraltet', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    Object.assign(U.extension, { ready: true, cart: true, version: VERSION_OLD })
    const { c, calls } = mkBasket()
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    assert.equal(calls.questions[0].text, 'PartSearch.basket.noExtensionOld')
    assert.equal(calls.questions[0].yes, 'PartSearch.basket.noExtensionConfirm')
    assert.equal(ORDERS().length, 1)
})

await t('P4 Abbrechen der einen Rückfrage bestellt nichts', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    Object.assign(U.extension, { ready: true, cart: true, version: VERSION_OLD })
    const { c, calls } = mkBasket({ answers: [false] })
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    assert.equal(ORDERS().length, 0)
    assert.equal(B.orderActive.value, false)
})

await t('P4 ganz ohne Erweiterung: eine Rückfrage mit den Auffälligkeiten', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)], { missing: 20, min_order: 50, total: 10 })])
    Object.assign(U.extension, { ready: false, cart: false, version: '' })
    const { c, calls } = mkBasket()
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    assert.match(calls.questions[0].text, /noExtensionAsk/)
})

await t('P4 Gegenfall: aktuelle Erweiterung legt im Portal ein und bestellt, ohne Rückfrage', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    const { c, calls } = mkBasket({ cart: control => done(control, control.job.lines.map(line => ({ id: line.id, status: 'added' }))) })
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 0)
    assert.equal(calls.cart.length, 1)
    assert.equal(ORDERS().length, 1)
})

await t('P4 Gegenfall: aktuelle Erweiterung mit Auffälligkeit: genau eine Rückfrage ohne Hinweis zur Erweiterung', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)], { missing: 20, min_order: 50, total: 10 })])
    const { c, calls } = mkBasket({ cart: control => done(control, control.job.lines.map(line => ({ id: line.id, status: 'added' }))) })
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    assert.doesNotMatch(calls.questions[0].text, /noExtension/)
    assert.equal(calls.cart.length, 1)
})

await t('P4 verabschiedet sich die Erweiterung nach der Rückfrage: nichts wird bestellt, keine zweite Rückfrage', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)], { missing: 20, min_order: 50, total: 10 })])
    const { c, calls } = mkBasket({ cart: control => control.reject(new U.PartSearchBrowserError('extension_missing')) })
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    assert.equal(ORDERS().length, 0)
    assert.equal(c.error.value, 'PartSearch.basket.extensionGone')
})

await t('P4 verabschiedet sich die Erweiterung ohne frühere Rückfrage: genau eine (nachträgliche) Rückfrage', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    const { c, calls } = mkBasket({ cart: control => control.reject(new U.PartSearchBrowserError('extension_missing')) })
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    assert.equal(ORDERS().length, 1)
})

await t('(b) Doppelklick auf Bestellen während der Rückfrage startet keinen zweiten Vorgang', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)], { missing: 20, min_order: 50, total: 10 })])
    const { c, calls } = mkBasket({ cart: control => done(control, control.job.lines.map(line => ({ id: line.id, status: 'added' }))) })
    const s = B.basket.value.suppliers[0]
    const first = c.order(s)
    const second = c.order(s)
    await sleep(10)
    const third = c.order(s)
    await Promise.all([first, second, third])
    assert.equal(calls.questions.length, 1)
    assert.equal(calls.cart.length, 1)
    assert.equal(ORDERS().length, 1)
    assert.equal(B.orderActive.value, false)
})

await t('(b) zweite Ansicht (Dialog und Seite) und zweiter Lieferant sind während der Rückfrage gesperrt', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)], { missing: 20, min_order: 50, total: 10 }), S('s2', [L(20, 'OC 47', 1)])])
    let answerFirst
    const gate = new Promise(resolve => { answerFirst = resolve })
    const a = mkBasket({ cart: control => done(control, control.job.lines.map(line => ({ id: line.id, status: 'added' }))) })
    const b = mkBasket({ cart: control => done(control, control.job.lines.map(line => ({ id: line.id, status: 'added' }))) })
    // die erste Ansicht wartet in der Rückfrage
    const slow = component('part-search-basket.vue', {
        provide: { ...i18n(), alerts: { question: async () => { await gate; return { isConfirmed: true } } }, toasts: { info() {}, success() {}, error() {} }, fillCartInBrowser: (job) => ({ promise: Promise.resolve({ ok: true, status: 'ok', lines: job.lines.map(line => ({ id: line.id, status: 'added' })) }), cancel() {} }) },
        expose: BASKET_EXPOSE,
    })
    const first = slow.order(B.basket.value.suppliers[0])
    await sleep(10)
    assert.equal(B.orderActive.value, true)
    assert.equal(b.c.locked.value, true)
    await b.c.order(B.basket.value.suppliers[1])
    await a.c.order(B.basket.value.suppliers[1])
    assert.equal(b.calls.questions.length + b.calls.cart.length + a.calls.cart.length, 0)
    answerFirst()
    await first
    assert.equal(B.orderActive.value, false)
    assert.equal(b.c.locked.value, false)
    assert.equal(ORDERS().length, 1)
})

await t('(b) nichts bleibt gesperrt: Abbruch der Rückfrage, Fehler beim Bestellen, Abbruch im Portal, Ladefehler', async () => {
    // Rückfrage abgebrochen
    resetAll([S('s1', [L(10, 'W 712', 1)], { missing: 20, min_order: 50, total: 10 })])
    let m = mkBasket({ answers: [false] })
    await m.c.order(B.basket.value.suppliers[0])
    assert.equal(B.orderActive.value, false)
    // Bestellfehler (ohne Erweiterung: nur Bestellung)
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    Object.assign(U.extension, { ready: false, cart: false, version: '' })
    server.orderFail = true
    m = mkBasket()
    await m.c.order(B.basket.value.suppliers[0])
    assert.equal(B.orderActive.value, false)
    assert.equal(m.c.busy.value, '')
    // Abbruch im Portal
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    m = mkBasket({ cart: control => { control.onCancel = () => control.resolve({ ok: false, status: 'cancelled', lines: [] }) } })
    const run = m.c.order(B.basket.value.suppliers[0])
    await sleep(20)
    m.c.cancelRun()
    await run
    assert.equal(B.orderActive.value, false)
    assert.equal(B.portalActive.value, false)
    assert.equal(ORDERS().length, 0)
    // Ladefehler
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    server.failLoad = Object.assign(new Error('Network Error'), { code: 'ERR_NETWORK' })
    m = mkBasket()
    await m.c.order(B.basket.value.suppliers[0])
    assert.equal(B.orderActive.value, false)
    assert.equal(m.c.error.value, 'PartSearch.error.network')
    assert.equal(m.calls.cart.length, 0)
})

await t('(b) Gegenfall: nach dem Ende kann der nächste Bestellvorgang starten', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)]), S('s2', [L(20, 'OC 47', 1)])])
    const m = mkBasket({ cart: control => done(control, control.job.lines.map(line => ({ id: line.id, status: 'added' }))) })
    await m.c.order(B.basket.value.suppliers[0])
    await m.c.order(B.basket.value.suppliers[0] ?? B.basket.value.suppliers[0])
    assert.equal(ORDERS().length, 2)
})

// ═════════════════ P5: Hinweise ═════════════════

async function cycle(sup, line, status = 'added') {
    server.basket = BASKET([sup])
    await B.loadBasket()
    B.setPortalState(sup, line, status, undefined, line.qty)
    server.basket = BASKET([])
    await B.loadBasket()
}

await t('P5 dieselbe Zeile 30-mal anlegen, vermerken, entfernen: ein Hinweis (auch bei wechselnder Menge)', async () => {
    resetAll([])
    for (let i = 0; i < 30; i++) {
        const sup = S('s1', [L(100 + i, 'W 712', (i % 5) + 1)])
        await cycle(sup, sup.lines[0])
    }
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].number, 'W 712')
})

await t('P5 je Teil und Lieferant ein Hinweis: andere Teile und andere Lieferanten behalten ihren', async () => {
    resetAll([])
    for (const [key, number] of [['s1', 'W 712'], ['s1', 'OC 47'], ['s2', 'W 712']]) {
        const sup = S(key, [L(200 + B.portalHints.value.length, number, 1)])
        await cycle(sup, sup.lines[0])
        await cycle(S(key, [L(300 + B.portalHints.value.length, number, 1)]), { id: 300 + B.portalHints.value.length - 1, number, brand: '', qty: 1 })
    }
    assert.equal(B.portalHints.value.length, 3)
})

await t('P5 Menge 2 -> 3 -> 2: der Hinweis „bitte anpassen“ verschwindet, wenn die Menge wieder stimmt', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 2)
    server.basket.suppliers[0].lines[0].qty = 3
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].kind, 'qty')
    server.basket.suppliers[0].lines[0].qty = 2
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 0)
})

await t('P5 Gegenfall: Hinweis bleibt, solange der Grund besteht, und lässt sich schließen', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 2)
    server.basket.suppliers[0].lines[0].qty = 3
    await B.loadBasket()
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    server.basket.suppliers[0].lines[0].qty = 4
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    B.closePortalHint(B.portalHints.value[0].key)
    assert.equal(B.portalHints.value.length, 0)
})

await t('P5 Gegenfall: Zeile entfernt: Hinweis „herausnehmen“ bleibt; ein Vermerk „nicht gefunden“ macht keinen', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2), L(11, 'OC 47', 1)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 2)
    B.setPortalState(sup, sup.lines[1], 'not_found', undefined, 1)
    server.basket.suppliers = []
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].kind, 'remove')
})

// ═════════════════ Merker des Vorgangs, Titel, Art des Hinweises ═════════════════

await t('Vorgang: ein alter Vorgang, der nach einem Wechsel der Firma endet, sperrt den neuen nicht', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2, { short: true })])])
    const holds = []
    const alerts = { question: () => new Promise(resolve => holds.push(resolve)) }
    const view = component('part-search-basket.vue', { provide: { ...i18n(), alerts, toasts: { info() {}, success() {}, error() {} }, fillCartInBrowser: () => ({ promise: Promise.resolve({ ok: true, status: 'ok', lines: [] }), cancel() {} }) }, expose: BASKET_EXPOSE })
    const old = view.order(B.basket.value.suppliers[0])
    await sleep(20)
    assert.equal(holds.length, 1)
    session.client = '20'
    server.basket = BASKET([S('s2', [L(50, 'ABC', 1, { short: true })], { vendor_id: null })])
    await B.loadBasket()
    const fresh = view.order(B.basket.value.suppliers[0])
    await sleep(20)
    assert.equal(holds.length, 2)
    holds[0]({ isConfirmed: true })          // der alte Vorgang endet still
    await sleep(20)
    holds[1]({ isConfirmed: true })          // der neue wird bestätigt und muss bestellen
    await fresh
    await old
    assert.equal(server.calls.filter(x => x.action === 'orderPartSearchBasket').length, 1)
    assert.equal(server.calls.find(x => x.action === 'orderPartSearchBasket').client, '20')
    assert.equal(view.error.value, '')
    assert.equal(B.orderActive.value, false)
    assert.equal(view.locked.value, false)
    session.client = '10'
})

await t('Vorgang: nach dem Wechsel der Firma endet der alte Lauf, danach läuft der neue und räumt Anzeige und Sperre selbst auf', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const jobs = []
    const fillCartInBrowser = job => {
        let finish
        const promise = new Promise(resolve => { finish = resolve })
        jobs.push({ job, finish })
        return { promise, cancel() {} }
    }
    const view = component('part-search-basket.vue', { provide: { ...i18n(), alerts: { question: async () => ({ isConfirmed: true }) }, toasts: { info() {}, success() {}, error() {} }, fillCartInBrowser }, expose: BASKET_EXPOSE })
    const old = view.order(B.basket.value.suppliers[0])
    await sleep(30)
    assert.equal(jobs.length, 1)
    assert.equal(view.busy.value, 's1')
    session.client = '20'                    // Wechsel der Firma mitten im Lauf; die Anzeige des alten Laufs sperrt noch
    server.basket = BASKET([S('s1', [L(50, 'ABC', 1)])])
    await B.loadBasket()
    await view.order(B.basket.value.suppliers[0])
    assert.equal(jobs.length, 1)             // solange der alte Lauf steht, startet kein neuer
    jobs[0].finish({ ok: true, status: 'ok', lines: [] })
    await old
    assert.equal(view.busy.value, '')
    assert.equal(view.run.value, null)
    const fresh = view.order(B.basket.value.suppliers[0])
    await sleep(30)
    assert.equal(jobs.length, 2)
    assert.equal(view.busy.value, 's1')
    assert.equal(view.run.value?.key, 's1')
    jobs[1].finish({ ok: true, status: 'ok', lines: [] })
    await fresh
    assert.equal(view.busy.value, '')
    assert.equal(view.run.value, null)
    assert.equal(view.locked.value, false)
    session.client = '10'
})

await t('Titel: der Lieferantenname wird im Titel der beiden Rückfragen entschärft, der Text nicht', async () => {
    const name = '<b>A&B</b> "x" \'y\''
    const entschaerft = '&lt;b&gt;A&amp;B&lt;/b&gt; &quot;x&quot; &#39;y&#39;'
    resetAll([S('s1', [L(10, 'W 712', 2, { short: true })], { name, vendor_id: null })])
    const { c, calls } = mkBasket({ answers: [false] })
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    assert.ok(calls.questions[0].title.includes(JSON.stringify(entschaerft).slice(1, -1)), calls.questions[0].title)
    assert.ok(!calls.questions[0].title.includes('<b>'))
    assert.ok(!calls.questions[0].text.includes('&amp;') && !calls.questions[0].text.includes('&lt;'))
    // Zurücknehmen
    const { c: v2, calls: c2 } = mkBasket({ answers: [false] })
    await v2.revert({ name, line_id: 3 })
    assert.equal(c2.questions.length, 1)
    assert.ok(c2.questions[0].title.includes(JSON.stringify(entschaerft).slice(1, -1)), c2.questions[0].title)
    assert.ok(!c2.questions[0].text.includes('&lt;'))
    // Gegenfall: ein gewöhnlicher Name bleibt unverändert
    const { c: v3, calls: c3 } = mkBasket({ answers: [false] })
    await v3.revert({ name: 'Müller GmbH', line_id: 3 })
    assert.ok(c3.questions[0].title.includes('Müller GmbH'))
})

await t('Hinweis: nach „herausnehmen“ liegt das Teil mit anderer Menge wieder im Korb: „anpassen“; bei gleicher Menge kein Hinweis', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 2)
    server.basket.suppliers = []
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].kind, 'remove')
    server.basket = BASKET([S('s1', [L(20, 'W 712', 3)])])
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].kind, 'qty')
    assert.equal(B.portalHints.value[0].qty, 2)
    // wieder entfernt: der Hinweis lautet wieder „herausnehmen“
    server.basket = BASKET([])
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].kind, 'remove')
    // zurück auf die Portalmenge: der Hinweis verschwindet
    server.basket = BASKET([S('s1', [L(21, 'W 712', 2)])])
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 0)
})

await t('Hinweis: Gegenfall: Teil bleibt draußen, der Hinweis bleibt „herausnehmen“; anderes Teil beim Lieferanten ändert die Art nicht', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 2)
    server.basket = BASKET([S('s1', [L(30, 'OC 47', 4)])])
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].kind, 'remove')
    server.basket = BASKET([S('s1', [L(30, 'OC 47', 5)])])
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].kind, 'remove')
})

// ═════════════════ UB-2: Fehlertexte ═════════════════

await t('UB-2 Netzfehler, Zeitüberschreitung und Serverfehler werden übersetzt, Meldungen des Servers bleiben wörtlich', () => {
    const tr = (key, p) => key + (p ? JSON.stringify(p) : '')
    assert.equal(U.partSearchErrorText(Object.assign(new Error('Network Error'), { code: 'ERR_NETWORK' }), tr), 'PartSearch.error.network')
    assert.equal(U.partSearchErrorText(Object.assign(new TypeError('Failed to fetch')), tr), 'PartSearch.error.network')
    assert.equal(U.partSearchErrorText(Object.assign(new TypeError('NetworkError when attempting to fetch resource.')), tr), 'PartSearch.error.network')
    assert.equal(U.partSearchErrorText(Object.assign(new Error('timeout of 30000ms exceeded'), { code: 'ECONNABORTED' }), tr), 'PartSearch.error.timeout')
    assert.equal(U.partSearchErrorText(Object.assign(new Error('Request failed with status code 502'), { response: { status: 502 } }), tr), 'PartSearch.error.server{"status":502}')
    assert.equal(U.partSearchErrorText(new Error('HTTP 500'), tr), 'PartSearch.error.server{"status":500}')
    assert.equal(U.partSearchErrorText(new U.PartSearchApiError({ text: 'X', payload: { message: 'Die Menge ist ungültig.' } }), tr), 'Die Menge ist ungültig.')
    assert.equal(U.partSearchErrorText(new U.PartSearchApiError({ text: 'X', payload: { message: 'HTTP 500' } }), tr), 'HTTP 500')
    assert.equal(U.partSearchErrorText(new U.PartSearchBrowserError('timeout', 'Zeit'), tr), 'Zeit')
    assert.equal(U.partSearchErrorText(new U.PartSearchBrowserError('timeout'), tr, 'vorgabe'), 'vorgabe')
    assert.equal(U.partSearchErrorText(new Error('etwas anderes'), tr), 'etwas anderes')
    assert.equal(U.partSearchErrorText({}, tr, 'vorgabe'), 'vorgabe')
    assert.equal(U.partSearchErrorText(new U.PartSearchSessionChanged(), tr), '')
})

await t('UB-2 Korb laden mit Netzfehler: übersetzter Text statt „Network Error“', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    server.failLoad = Object.assign(new Error('Network Error'), { code: 'ERR_NETWORK' })
    const { c } = mkBasket()
    await c.load()
    assert.equal(c.loadError.value, 'PartSearch.error.network')
    server.failLoad = Object.assign(new Error('timeout of 1000ms exceeded'), { code: 'ECONNABORTED' })
    await c.load()
    assert.equal(c.loadError.value, 'PartSearch.error.timeout')
    server.failLoad = null
    await c.load()
    assert.equal(c.loadError.value, '')
})

await t('UB-2 Suchkarte: Netzfehler der Suche und der Übernahme in den Korb sind übersetzt', async () => {
    resetAll([])
    const card = mkCard((params, cb, signal, resolve, reject) => reject(Object.assign(new Error('Network Error'), { code: 'ERR_NETWORK' })))
    card.query.value = 'W 712'
    await card.search()
    assert.equal(card.error.value, 'PartSearch.error.network')
})

await t('UB-2 in den Fehleranzeigen der Teilesuche steht kein roher e.message mehr', () => {
    const roh = []
    for (const file of fs.readdirSync(FEATURE + 'components').filter(f => f.endsWith('.vue'))) {
        const text = fs.readFileSync(FEATURE + 'components/' + file, 'utf8')
        text.split('\n').forEach((line, i) => {
            if (/\b(e|error|failure)\.message\b/.test(line) && !/partSearchErrorText/.test(line) && !/\{\{ failure\.message \}\}/.test(line) && !/failure\.message\)/.test(line) && !/state\.message/.test(line)) roh.push(`${file}:${i + 1}: ${line.trim()}`)
        })
    }
    assert.deepEqual(roh, [])
})


// ═════════════════ Runde 6: Grund, Rückfrage, Portalmenge, Sitzungswechsel, Fehlertexte, leeres Feld ═════════════════

const noHitStage1 = cb => {
    cb({ type: 'start', is_number: true, markup: null, own: [], sources: [{ id: 1, stage: 1, priority: 1, name: 'Hart' }] })
    cb({ type: 'source', id: 1, status: 'ok', offers: [{ number: 'W 712', exact: true, price: 5, available: true, tiers: [T('2027-01-04', 20)] }] })
}

await t('B1 der Server startet die zweite Stufe im selben Strom: der Grund steht da', async () => {
    resetAll([])
    const card = mkCard((params, cb, signal, resolve) => {
        noHitStage1(cb)
        cb(stageEvent)
        cb({ type: 'source', id: 3, status: 'ok', offers: [] })
        cb({ type: 'done', hit: false, ai_possible: true, web_possible: false, pending: null })
        resolve()
    })
    card.query.value = 'W 712'
    await card.search()
    assert.equal(card.why.value?.kind, 'late')
    assert.match(card.whyText.value, /stageWhy\.late/)
})

await t('B1 Gegenfälle: Knopf „Auch bei eBay“ und „Claude fragen“ nennen keinen Grund, auch nach einer Stufe im selben Strom ohne Treffer', async () => {
    resetAll([])
    const card = mkCard((params, cb, signal, resolve) => {
        if (!params.from) { noHitStage1(cb); cb({ type: 'done', hit: true, ai_possible: true, web_possible: true, pending: null }) }
        else if (params.from === 'web') { cb(stageEvent); cb({ type: 'done', hit: true, ai_possible: true, web_possible: false, pending: null }) }
        else { cb({ type: 'stage', stage: 'ai', sources: [{ id: 'ai', stage: 3, name: 'Claude' }] }); cb({ type: 'done', hit: true, ai_possible: false, web_possible: false, pending: null }) }
        resolve()
    })
    card.query.value = 'W 712'
    await card.search()
    await card.more('web')
    assert.equal(card.why.value, null)
    await card.more('ai')
    assert.equal(card.why.value, null)
    assert.equal(card.whyText.value, '')
})

await t('B1 von selbst angestoßene Stufe (Browser-Quelle, pending) nennt den Grund weiterhin', async () => {
    resetAll([])
    const card = mkCard((params, cb, signal, resolve) => {
        if (!params.from) { noHitStage1(cb); cb({ type: 'done', hit: false, ai_possible: true, web_possible: true, pending: 'web' }) }
        else { cb(stageEvent); cb({ type: 'done', hit: false, ai_possible: true, web_possible: false, pending: null }) }
        resolve()
    })
    card.query.value = 'W 712'
    await card.search()
    await sleep(10)
    assert.equal(card.why.value?.kind, 'late')
})

await t('B2 Rückfrage mit mehreren Punkten: ein Punkt je Zeile, Text bleibt Text (Sonderzeichen unverändert)', async () => {
    const name = 'Müller & Söhne <b>"x"</b>'
    resetAll([S('s1', [L(10, 'W 712', 2), L(11, 'OC 47', 1, { short: true, late: true })], { name, missing: 47.03, min_order: 100 })])
    const { c, calls } = mkBasket({ answers: [false] })
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    const q = calls.questions[0]
    assert.equal(q.keep, true)
    const lines = q.text.split('\n')
    assert.ok(lines.length >= 2)
    assert.ok(lines.every(line => line.startsWith('• ')))
    // Der Titel ist HTML und trägt den Namen entschärft; der Text bleibt Text
    assert.ok(q.title.includes(JSON.stringify('Müller &amp; Söhne &lt;b&gt;&quot;x&quot;&lt;/b&gt;').slice(1, -1)), q.title)
})

await t('B2 alerts.question: optionaler letzter Schalter, Text nie als HTML, Klasse mit Zeilenwechsel im Stil', () => {
    const alerts = fs.readFileSync(ROOT + 'src/core/utils/alerts.js', 'utf8')
    const q = alerts.slice(alerts.indexOf('export const question'))
    assert.match(q, /question = \(text, title = '', confirmText = 'OK', cancelText = 'Abbrechen', keepLines = false\)/)
    assert.match(q, /keepLines \? \{ \.\.\.customCss, htmlContainer: 'oserp-swal-lines' \} : customCss/)
    assert.doesNotMatch(q, /\bhtml:/)
    const css = fs.readFileSync(ROOT + 'src/style.css', 'utf8')
    assert.match(css, /\.swal2-html-container\.oserp-swal-lines\s*\{[^}]*white-space:\s*pre-line/)
})

await t('B2 Gegenfall: eine Rückfrage mit nur einem Satz (ohne Erweiterung) braucht keine Zeilen', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    Object.assign(U.extension, { ready: false, search: false, cart: false, version: '' })
    const { c, calls } = mkBasket({ answers: [false] })
    await c.order(B.basket.value.suppliers[0])
    assert.equal(calls.questions.length, 1)
    assert.ok(!calls.questions[0].text.includes('\n'))
})

/** Zeile im Portal mit Menge 3 (Lauf abgebrochen), danach ändert der Benutzer die Korbmenge */
async function portalThree(qty) {
    resetAll([S('s1', [L(10, 'W 712', 3)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'added', undefined, 3)
    const set = async n => { server.basket.suppliers[0].lines[0].qty = n; await B.loadBasket() }
    return set
}

await t('B3 Portalmenge 3: Korbmenge 2 zeigt den Hinweis, 3 löscht ihn, 2 zeigt ihn wieder', async () => {
    const set = await portalThree()
    await set(2)
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].kind, 'qty')
    assert.equal(B.portalHints.value[0].qty, 3)
    await set(3)
    assert.equal(B.portalHints.value.length, 0)
    assert.equal(B.portalStates[10].status, 'added')
    await set(2)
    assert.equal(B.portalHints.value.length, 1)
    assert.equal(B.portalHints.value[0].qty, 3)
    await set(4)
    assert.equal(B.portalHints.value.length, 1)
    await set(3)
    assert.equal(B.portalHints.value.length, 0)
})

await t('B3 viele Wechsel: je Teil und Lieferant höchstens ein Hinweis, Vermerk behält die Portalmenge', async () => {
    const set = await portalThree()
    for (let i = 0; i < 30; i++) {
        await set(i % 2 ? 3 : 2)
        assert.ok(B.portalHints.value.length <= 1)
    }
    assert.equal(B.portalStates[10].qty ?? B.portalStates[10].wanted, 3)
})

await t('B3 ein geschlossener Hinweis kommt ohne neue Änderung nicht wieder', async () => {
    const set = await portalThree()
    await set(2)
    B.closePortalHint(B.portalHints.value[0].key)
    await B.loadBasket()
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 0)
    await set(4)
    assert.equal(B.portalHints.value.length, 1)
})

await t('B3 zusammengefasste Zeilen (1 + 2 im Portal als 3): eine Zeile ändern, Hinweis; zurück, kein Hinweis', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1), L(11, 'W 712', 2)])])
    const sup = B.basket.value.suppliers[0]
    for (const line of sup.lines) B.setPortalState(sup, line, 'added', undefined, 3)
    server.basket.suppliers[0].lines[0].qty = 2
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 1)
    server.basket.suppliers[0].lines[0].qty = 1
    await B.loadBasket()
    assert.equal(B.portalHints.value.length, 0)
})

await t('B3 Gegenfälle: der Vermerk endet bei der Bestellung; ein Vermerk ohne Teil im Portal fällt bei Mengenänderung weg ohne Hinweis', async () => {
    const set = await portalThree()
    await set(2)
    await B.orderBasket([10])
    assert.equal(B.portalStates[10], undefined)
    resetAll([S('s1', [L(10, 'W 712', 3)])])
    const sup = B.basket.value.suppliers[0]
    B.setPortalState(sup, sup.lines[0], 'not_found', undefined, 3)
    server.basket.suppliers[0].lines[0].qty = 2
    await B.loadBasket()
    assert.equal(B.portalStates[10], undefined)
    assert.equal(B.portalHints.value.length, 0)
})

await t('B3 Sitzungswechsel: Vermerk und Hinweis sind weg', async () => {
    const set = await portalThree()
    await set(2)
    session.client = '11'
    assert.equal(B.portalHints.value.length, 0)
    assert.deepEqual(Object.keys(B.portalStates), [])
    session.client = '10'
})

await t('U1 Firmenwechsel, während die Bestellanfrage beim Server liegt: in der neuen Firma erscheint nichts', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const { c } = mkBasket({ cart: control => { control.onProgress({ line: 10, status: 'added' }); done(control, [{ id: 10, status: 'added' }]) } })
    let release
    server.holdOrder = new Promise(resolve => { release = resolve })
    const order = c.order(B.basket.value.suppliers[0])
    await sleep(40)
    session.client = '11'
    release()
    await order
    assert.equal(c.error.value, '')
    assert.deepEqual(c.notices.value, [])
    assert.deepEqual(Object.keys(B.portalStates), [])
    assert.deepEqual(B.portalHints.value, [])
    assert.equal(B.portalActive.value, false)
    assert.equal(B.orderActive.value, false)
    session.client = '10'
})

await t('U1 Firmenwechsel, während ein Fehler der Bestellung unterwegs ist (Shop): keine Meldung der alten Firma', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)], { vendor_id: null })])
    const { c } = mkBasket()
    let release
    server.holdOrder = new Promise(resolve => { release = resolve })
    server.orderFail = true
    const order = c.order(B.basket.value.suppliers[0])
    await sleep(40)
    session.client = '11'
    release()
    await order
    assert.equal(c.error.value, '')
    session.client = '10'
})

await t('U1 Gegenfall: derselbe Fehler ohne Wechsel wird gemeldet', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)], { vendor_id: null })])
    const { c } = mkBasket()
    server.orderFail = true
    await c.order(B.basket.value.suppliers[0])
    assert.equal(c.error.value, 'DB sagt nein')
})

await t('U2 Neuladen vor dem Bestellen hängt, die Firma wechselt: der alte Vorgang endet still (nichts eingelegt, nichts bestellt, keine Meldung)', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const { c, calls } = mkBasket({ cart: control => done(control, [{ id: 10, status: 'added' }]) })
    let release
    server.holdLoad = new Promise(resolve => { release = resolve })
    const order = c.order(B.basket.value.suppliers[0])
    await sleep(20)
    session.client = '11'
    release()
    await order
    assert.equal(c.error.value, '')
    assert.equal(calls.cart.length, 0)
    assert.equal(calls.questions.length, 0)
    assert.equal(server.calls.filter(x => x.action === 'orderPartSearchBasket').length, 0)
    session.client = '10'
})

await t('U2 dasselbe, und die neue Firma hat schon einen gleich aussehenden Block geladen: nichts wird eingelegt oder bestellt', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const { c, calls } = mkBasket({ cart: control => done(control, [{ id: 10, status: 'added' }]) })
    let release
    server.holdLoad = new Promise(resolve => { release = resolve })
    const order = c.order(B.basket.value.suppliers[0])
    await sleep(20)
    session.client = '11'
    server.holdLoad = null
    await B.loadBasket()
    assert.ok(B.basket.value)
    release()
    await order
    assert.equal(calls.cart.length, 0)
    assert.equal(server.calls.filter(x => x.action === 'orderPartSearchBasket').length, 0)
    assert.equal(c.error.value, '')
    session.client = '10'
})

await t('U2 die Erweiterung fehlt, die zweite Rückfrage ist offen, die Firma wechselt: es wird nichts bestellt', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)])])
    const alerts = { question: async () => { session.client = '11'; return { isConfirmed: true } } }
    const fillCartInBrowser = () => ({ promise: Promise.reject(new U.PartSearchBrowserError('extension_missing')), cancel() {} })
    const own = component('part-search-basket.vue', { provide: { ...i18n(), alerts, toasts: { info() {}, success() {}, error() {} }, fillCartInBrowser }, expose: BASKET_EXPOSE })
    await own.order(B.basket.value.suppliers[0])
    assert.equal(server.calls.filter(x => x.action === 'orderPartSearchBasket').length, 0)
    assert.equal(own.error.value, '')
    session.client = '10'
})

await t('U2 die Erweiterung verabschiedet sich, und die Firma wechselt erst am Ende des Laufs: keine Meldung „Erweiterung weg“, nichts bestellt', async () => {
    resetAll([S('s1', [L(10, 'W 712', 2)], { missing: 5, min_order: 50 })])
    const stop = Vue.watch(B.portalActive, value => { if (!value) session.client = '11' }, { flush: 'sync' })
    const fillCartInBrowser = () => ({ promise: Promise.reject(new U.PartSearchBrowserError('extension_missing')), cancel() {} })
    const own = component('part-search-basket.vue', { provide: { ...i18n(), alerts: { question: async () => ({ isConfirmed: true }) }, toasts: { info() {}, success() {}, error() {} }, fillCartInBrowser }, expose: BASKET_EXPOSE })
    try {
        await own.order(B.basket.value.suppliers[0])
    } finally {
        stop()
    }
    assert.equal(own.error.value, '')
    assert.equal(server.calls.filter(x => x.action === 'orderPartSearchBasket').length, 0)
    session.client = '10'
})

await t('U2 Firmenwechsel beim Zurücknehmen (Rückfrage offen): nichts wird zurückgenommen', async () => {
    resetAll([])
    const alerts = { question: async () => { session.client = '11'; return { isConfirmed: true } } }
    const own = component('part-search-basket.vue', { provide: { ...i18n(), alerts, toasts: { info() {}, success() {}, error() {} }, fillCartInBrowser: () => null }, expose: BASKET_EXPOSE })
    await own.revert({ name: 'Hart', line_id: 5 })
    assert.equal(server.calls.filter(x => x.action === 'revertPartSearchBasket').length, 0)
    session.client = '10'
})

await t('U1 Korb laden: Ladefehler der alten Firma erscheint nach dem Wechsel nicht', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    const { c } = mkBasket()
    let release
    server.holdLoad = new Promise((resolve, reject) => { release = reject })
    const pending = c.load()
    await sleep(10)
    session.client = '11'
    release(Object.assign(new Error('Network Error'), { code: 'ERR_NETWORK' }))
    await pending
    assert.equal(c.loadError.value, '')
    session.client = '10'
})

await t('U1 Suchkarte: Suche, die auf den Kalender wartet, startet nach dem Wechsel nicht', async () => {
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    B.basket.value.calendar.today = '2020-01-01'
    let release
    server.holdLoad = new Promise(resolve => { release = resolve })
    let streams = 0
    const card = mkCard((params, cb, signal, resolve) => { streams++; resolve() })
    card.query.value = 'W 712'
    const searching = card.search()
    await sleep(10)
    session.client = '11'
    server.holdLoad = null
    release()
    await searching
    assert.equal(streams, 0)
    session.client = '10'
})

await t('U1 Suchkarte: Übernahme in den Korb, deren Antwort erst nach dem Wechsel kommt, zeigt keine Warnung', async () => {
    resetAll([])
    const card = mkCard(() => {})
    let release
    axios.post = (orig => async (url, body) => {
        if (body.action === 'addPartSearchBasket') await new Promise(resolve => { release = resolve })
        return orig(url, body)
    })(axios.post)
    const placing = card.placeInBasket({ sourceId: 1, supplier: 'Hart', brand: '', url: null, tiers: [], number: 'W 712' }, { id: 1 }, { number: 'W 712', description: '', qty: 1, cost: 5 }, { oe_id: 1, orderitem_id: 2 })
    await sleep(10)
    session.client = '11'
    release()
    await placing
    assert.equal(card.basketWarning.value, '')
    session.client = '10'
})

await t('U3 unlesbare Antwort und Abbruch: übersetzter Text, beim Abbruch keiner', () => {
    const tr = (key, p) => key + (p ? JSON.stringify(p) : '')
    assert.equal(U.partSearchErrorText(new SyntaxError('Unexpected token \'<\', "<br />" is not valid JSON'), tr), 'PartSearch.error.invalid')
    assert.equal(U.partSearchErrorText(new SyntaxError('JSON.parse: unexpected character at line 1 column 1 of the JSON data'), tr), 'PartSearch.error.invalid')
    for (const e of [Object.assign(new Error('canceled'), { code: 'ERR_CANCELED' }), new Error('canceled'), new Error('The user aborted a request.'), Object.assign(new Error('The operation was aborted.'), { name: 'AbortError' }), Object.assign(new Error('x'), { name: 'CanceledError' })]) {
        assert.equal(U.partSearchErrorText(e, tr, 'vorgabe'), '', e.message)
    }
    // Gegenfälle: andere Meldungen bleiben, wie sie waren
    assert.equal(U.partSearchErrorText(new Error('Die Menge ist ungültig'), tr), 'Die Menge ist ungültig')
    assert.equal(U.partSearchErrorText(new Error('Network Error'), tr), 'Network Error')
    assert.equal(U.partSearchErrorText(Object.assign(new Error('Network Error'), { code: 'ERR_NETWORK' }), tr), 'PartSearch.error.network')
})

await t('U3 eine Zeile des Suchstroms ist kein JSON: die Suchkarte zeigt den übersetzten Text', async () => {
    resetAll([])
    const realFetch = globalThis.fetch
    globalThis.fetch = async () => new Response('<br />Warning: x\n{"type":"done"}\n')
    try {
        const card = component('part-search.section.card.vue', {
            provide: { ...i18n(), searchInBrowser: () => ({ promise: new Promise(() => {}), cancel() {} }), alerts: {}, axios: { post: async () => ({}) } },
            props: { carId: null, taxzoneId: null, transdate: '', reqdate: '' },
            expose: CARD_EXPOSE,
        })
        card.query.value = 'W 712'
        await card.search()
        assert.equal(card.error.value, 'PartSearch.error.invalid')
    } finally {
        globalThis.fetch = realFetch
    }
})

await t('U3 Abbruch durch den Benutzer in einer Quelle im eigenen Browser und beim Strom: kein Fehlertext', async () => {
    resetAll([])
    const card = mkCard((params, cb, signal, resolve, reject) => reject(Object.assign(new Error('canceled'), { code: 'ERR_CANCELED' })))
    card.query.value = 'W 712'
    await card.search()
    assert.equal(card.error.value, '')
})

await t('U4 Suchfeld mit dem Kreuz geleert (Wert null): kein Fehler, Knopf aus, Suche tut nichts', async () => {
    resetAll([])
    let streams = 0
    const card = mkCard((params, cb, signal, resolve) => { streams++; resolve() })
    card.query.value = null
    assert.equal(card.queryText(), '')
    await card.search()
    await card.more('web')
    assert.equal(streams, 1)
    card.reset()
    // die Vorlage rechnet nicht mit query.trim()
    const source = fs.readFileSync(FEATURE + 'components/part-search.section.card.vue', 'utf8')
    assert.doesNotMatch(source, /\bquery(\.value)?\.trim\(/)
    assert.match(source, /:disabled="queryText\(\)\.length < 3"/)
})

await t('U4 in keiner Vorlage und keinem Skript wird ein v-model-Feld ungeschützt gekürzt oder gemessen', () => {
    const fehler = []
    for (const file of fs.readdirSync(FEATURE + 'components').filter(f => f.endsWith('.vue'))) {
        const text = fs.readFileSync(FEATURE + 'components/' + file, 'utf8')
        for (const name of new Set([...text.matchAll(/v-model="([\w.]+)"/g)].map(m => m[1]))) {
            const re = new RegExp(`(?<![\\w.])${name.replace(/\./g, '\\.')}(\\.value)?\\.(trim|toLowerCase|toUpperCase|length|replace|split|startsWith|match)\\b`, 'g')
            for (const m of text.matchAll(re)) fehler.push(`${file}: ${m[0]}`)
        }
    }
    assert.deepEqual(fehler, [])
})

await t('Feiertage: nach dem Firmenwechsel werden sie für die neue Firma noch einmal angefordert', async () => {
    stopAllViews()
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    const holidayCalls = () => server.calls.filter(x => x.action === 'getPublicHolidays').map(x => [x.client, x.data.year])
    const card = component('part-search.section.card.vue', {
        provide: { ...i18n(), searchInBrowser: () => null, alerts: {} },
        props: { carId: null, taxzoneId: null, transdate: '', reqdate: '' },
        expose: CARD_EXPOSE,
    })
    for (const f of card.hooks.mounted) await f()
    const first = holidayCalls().length
    assert.ok(first >= 1)
    assert.ok(holidayCalls().every(h => h[0] === '10'))
    session.client = '11'
    await sleep(60)
    assert.ok(holidayCalls().length > first)
    assert.ok(holidayCalls().slice(first).every(h => h[0] === '11'))
    // gleiche Sitzung: nicht noch einmal
    const count = holidayCalls().length
    await B.loadBasket()
    await sleep(20)
    assert.equal(holidayCalls().length, count)
    session.client = '10'
    await sleep(60)
})

await t('„Gebraucht bis“: die wartende Speicherung (600 ms) schreibt nach dem Wechsel nichts in die neue Sitzung', async () => {
    stopAllViews()
    resetAll([S('s1', [L(10, 'W 712', 1)])])
    const saved = []
    const own = { ...oserp, setConfigValue: (key, value) => saved.push([session.client, key, value]) }
    const card = component('part-search.section.card.vue', {
        provide: { ...i18n({ oserpStore: () => own }), searchInBrowser: () => null, alerts: {}, axios: { post: async () => ({}) } },
        props: { carId: null, taxzoneId: null, transdate: '', reqdate: '' },
        expose: [...CARD_EXPOSE, 'setNeeded', 'neededDays', 'neededMode'],
    })
    for (const f of card.hooks.mounted) await f()
    card.setNeeded('days', 5)
    session.client = '11'
    await tick()
    await sleep(700)
    assert.deepEqual(saved.filter(x => x[1] === 'part_search_needed'), [])
    // Gegenfall: ohne Wechsel wird gespeichert
    session.client = '10'
    await tick()
    card.setNeeded('days', 6)
    await sleep(700)
    assert.deepEqual(saved.filter(x => x[1] === 'part_search_needed'), [['10', 'part_search_needed', 'days:6']])
})

await t('Zurücknehmen: die Meldung nennt, wie viele Teile wieder im Korb sind, und bei dropped die verworfenen', async () => {
    const run = async result => {
        resetAll([])
        server.lastRevert = result
        const calls = []
        const own = component('part-search-basket.vue', { provide: { ...i18n(), alerts: { question: async () => ({ isConfirmed: true }) }, toasts: { info() {}, error() {}, success: m => calls.push(m) }, fillCartInBrowser: () => null }, expose: BASKET_EXPOSE })
        await own.revert({ name: 'Hart', line_id: 5, order_oe_id: 7 })
        return calls
    }
    assert.deepEqual(await run({ lines: 3, ordnumber: 'B1', deleted: true }), ['PartSearch.basket.last.reverted{"count":3}#3'])
    assert.deepEqual(await run({ lines: 3, dropped: 0 }), ['PartSearch.basket.last.reverted{"count":3}#3'])
    assert.deepEqual(await run({ lines: 3, dropped: 1 }), ['PartSearch.basket.last.reverted{"count":2}#2 PartSearch.basket.last.revertedDropped{"count":1}#1'])
    assert.deepEqual(await run({ lines: 2, dropped: 2 }), ['PartSearch.basket.last.reverted{"count":0}#0 PartSearch.basket.last.revertedDropped{"count":2}#2'])
    // Unsinniges dropped (größer als lines, negativ, Text) verfälscht die Zahl nicht
    assert.deepEqual(await run({ lines: 2, dropped: 9 }), ['PartSearch.basket.last.reverted{"count":0}#0 PartSearch.basket.last.revertedDropped{"count":2}#2'])
    assert.deepEqual(await run({ lines: 2, dropped: -1 }), ['PartSearch.basket.last.reverted{"count":2}#2'])
    assert.deepEqual(await run({ lines: 2, dropped: 'x' }), ['PartSearch.basket.last.reverted{"count":2}#2'])
})

await t('Zurücknehmen: Mehrzahlformen der Meldungen in beiden Sprachen (1 und mehrere)', () => {
    const core = require('@intlify/message-compiler')
    for (const lang of ['de', 'en']) {
        const json = JSON.parse(fs.readFileSync(FEATURE + `locales/${lang}.json`, 'utf8')).PartSearch.basket.last
        for (const key of ['reverted', 'revertedDropped']) {
            const forms = json[key].split('|')
            assert.equal(forms.length, 2, `${lang} ${key}`)
            assert.ok(forms.every(f => f.includes('{count}')), `${lang} ${key}`)
        }
    }
})

await t('Mengen: gesuchte Menge wie PHP (mindestens 1, kaufmännisch gerundet, höchstens 9999), Staffelmenge nur als Zahl oder Text', () => {
    const tiers = [{ arrival: '2026-12-29', qty: 1 }, { arrival: '2026-12-30', qty: 5 }]
    const day = qty => B.arrivalForQty(tiers, qty)
    // 0, '0', -3, [], false, null, Text → 1 (Staffel 1 reicht); 2.5 → 3, 2.4 → 2, 10000 → 9999
    for (const qty of [0, '0', -3, [], false, null, 'abc', '', {}, true, 0.4]) assert.equal(day(qty), '2026-12-29', JSON.stringify(qty))
    for (const qty of [1.5, 2.4, 2.5, '2.5', ' 3 ', 5, 4.5, '+2']) assert.equal(day(qty), '2026-12-30', JSON.stringify(qty))
    assert.equal(day('1e1'), null)
    assert.equal(B.arrivalForQty([{ arrival: '2026-12-29', qty: 9999 }], 10000), '2026-12-29')
    assert.equal(B.arrivalForQty([{ arrival: '2026-12-29', qty: 9999 }], 1e12), '2026-12-29')
    assert.equal(B.offerArrival({ tiers: [{ arrival: '2026-12-29', qty: 2 }] }, 2.4).short, false)
    assert.equal(B.offerArrival({ tiers: [{ arrival: '2026-12-29', qty: 2 }] }, 2.5).short, true)
    // Korbzeile (exact): Dezimalmenge bleibt, wie die Datenbank sie rechnet
    assert.equal(B.offerArrival({ tiers: [{ arrival: '2026-12-29', qty: 2 }] }, 2.4, true).short, true)
    assert.equal(B.offerArrival({ tiers: [{ arrival: '2026-12-29', qty: 0.5 }] }, 0.5, true).short, false)
    // Staffelmenge: Liste und Objekt haben keine Menge
    assert.equal(B.tiersStock([{ qty: [2] }]), null)
    assert.equal(B.tiersStock([{ qty: { qty: 2 } }]), null)
    assert.equal(B.tiersStock([{ qty: ['2'] }]), null)
    assert.equal(B.tiersStock([{ qty: '2' }, { qty: 3 }]), 5)
    assert.equal(B.tiersStock([{ qty: 1.5 }]), 1.5)
    assert.equal(B.arrivalForQty([{ arrival: '2026-12-29', qty: [2] }], 50), '2026-12-29')
})

// ═════════════════ UB-3: Knöpfe ═════════════════

await t('UB-3 jeder Symbolknopf der Teilesuche hat title und aria-label', () => {
    const fehler = []
    let count = 0
    const walk = (node, file) => {
        if (node.type === 1 && node.tag === 'v-btn') {
            const names = node.props.map(p => (p.type === 6 ? p.name : p.arg?.content ? (p.name === 'bind' ? p.arg.content : `v-${p.name}:${p.arg.content}`) : p.name))
            const textual = (node.children || []).some(c => (c.type === 2 && c.content.trim()) || c.type === 5 || c.type === 8)
            if (names.includes('icon') || (names.includes('prepend-icon') && !textual)) {
                count++
                if (!(names.includes('title') && names.includes('aria-label'))) fehler.push(`${file}:${node.loc.start.line}`)
            }
        }
        for (const child of node.children || []) walk(child, file)
    }
    for (const file of fs.readdirSync(FEATURE + 'components').filter(f => f.endsWith('.vue'))) {
        const { descriptor } = sfc.parse(fs.readFileSync(FEATURE + 'components/' + file, 'utf8'))
        walk(descriptor.template.ast, file)
    }
    assert.ok(count >= 7, `nur ${count} Symbolknöpfe gefunden`)
    assert.deepEqual(fehler, [])
})

// ═════════════════ Sprachdateien und Übersetzen ═════════════════

await t('alle .vue übersetzen fehlerfrei', () => {
    const files = [...fs.readdirSync(FEATURE + 'components').map(f => FEATURE + 'components/' + f), ...fs.readdirSync(FEATURE + 'views').map(f => FEATURE + 'views/' + f)].filter(f => f.endsWith('.vue'))
    for (const file of files) {
        const { descriptor, errors } = sfc.parse(fs.readFileSync(file, 'utf8'), { filename: file })
        assert.deepEqual(errors, [], file)
        const script = sfc.compileScript(descriptor, { id: 'x', inlineTemplate: false })
        const template = sfc.compileTemplate({ source: descriptor.template.content, filename: file, id: 'x', compilerOptions: { bindingMetadata: script.bindings } })
        assert.deepEqual(template.errors, [], file)
    }
})

await t('Sprachdateien: gleiche Schlüssel und Platzhalter, alle benutzten Schlüssel da, kein nacktes @, baseCompile', () => {
    const core = require('@intlify/message-compiler')
    const de = JSON.parse(fs.readFileSync(FEATURE + 'locales/de.json', 'utf8'))
    const en = JSON.parse(fs.readFileSync(FEATURE + 'locales/en.json', 'utf8'))
    const flat = (o, p = '') => Object.entries(o).flatMap(([k, v]) => (typeof v === 'object' && v ? flat(v, p + k + '.') : [[p + k, v]]))
    const fd = Object.fromEntries(flat(de))
    const fe = Object.fromEntries(flat(en))
    assert.deepEqual(Object.keys(fd).filter(k => !(k in fe)), [])
    assert.deepEqual(Object.keys(fe).filter(k => !(k in fd)), [])
    const placeholders = text => [...String(text).matchAll(/\{([a-zA-Z_]+)\}/g)].map(m => m[1]).sort().join(',')
    const fehler = []
    for (const key of Object.keys(fd)) {
        if (placeholders(fd[key]) !== placeholders(fe[key])) fehler.push(`Platzhalter ${key}`)
        if ((String(fd[key]).split('|').length) !== (String(fe[key]).split('|').length)) fehler.push(`Mehrzahlformen ${key}`)
        if (/(^|[^{'])@(?!['}])/.test(String(fd[key]).replace(/\{'@'\}/g, '')) || /(^|[^{'])@(?!['}])/.test(String(fe[key]).replace(/\{'@'\}/g, ''))) fehler.push(`nacktes @ ${key}`)
        for (const [lang, text] of [['de', fd[key]], ['en', fe[key]]]) {
            const errors = []
            try { core.baseCompile(String(text), { onError: e => errors.push(e.message) }) } catch (e) { errors.push(e.message) }
            if (errors.length) fehler.push(`baseCompile ${lang} ${key}`)
        }
        if (/ß|ä|ö|ü/i.test(fe[key]) && !/[a-z]/i.test(fe[key].replace(/[äöüß]/gi, ''))) fehler.push(`en ${key}`)
    }
    assert.deepEqual(fehler, [])
    // benutzte Schlüssel (wörtlich genannt) müssen vorhanden sein
    const walk = d => fs.readdirSync(d, { withFileTypes: true }).flatMap(e => (e.isDirectory() ? walk(d + '/' + e.name) : [d + '/' + e.name]))
    const text = walk(FEATURE).filter(f => /\.(vue|js)$/.test(f)).map(f => fs.readFileSync(f, 'utf8')).join('\n')
    const fehlend = new Set()
    for (const m of text.matchAll(/'(PartSearch\.[A-Za-z0-9_.]+)'/g)) if (!(m[1] in fd) && !Object.keys(fd).some(k => k.startsWith(m[1] + '.'))) fehlend.add(m[1])
    assert.deepEqual([...fehlend], [])
})

console.log(`\n${ok} Prüfungen bestanden, ${bad} Fehler`)
if (bad) process.exit(1)
console.log('Alles in Ordnung')
process.exit(0)
