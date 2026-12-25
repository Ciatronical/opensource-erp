// src/features/part-search/composables/usePartSearchBasket.js
//
// Online-Teilesuche: Bestellkorb. Übernommene Teile sammeln sich je Lieferant,
// bis bestellt wird. Gerechnet wird in der Datenbank (Summen, Mindestbestellwert,
// Ankunft, Ausweichmöglichkeiten) — hier stehen der gemeinsame Stand für
// Suchkarte, Dialog und Seite, die Aufrufe und der Auftrag an die
// Browser-Erweiterung, die Teile im Portal in den Warenkorb zu legen.
// Beschreibung: dev/teilesuche.md

import { computed, reactive, ref, watch } from 'vue'
import { partSearchCall, extension, extensionOutdated, watchExtension, PartSearchBrowserError, PartSearchSessionChanged } from './usePartSearch.js'

/**
 * Stand des Bestellkorbs (getPartSearchBasket), null solange nichts geladen ist:
 *   calendar   {today: 'JJJJ-MM-TT', workdays: ['JJJJ-MM-TT', …]}
 *   count      Zahl der offenen Zeilen
 *   suppliers  [{key, name, source_id, vendor_id, url, stage, total, min_order, missing, late, urgent, short,
 *                move_all: null | {source_id, supplier, count, of, total, basket_total, min_order},
 *                lines: [{id, parts_id, number, brand, description, qty, price, total, url, oe_id, orderitem_id,
 *                         ordnumber, customer, plate, needed_date, arrival, late, urgent, short, stock, employee, suggest,
 *                         alternatives: [{index, source_id, supplier, number, brand, price, arrival, in_stock, on_time, reaches, stage, min_order, basket_total}]}]}]
 * Ältere Datenbanken kennen stage, short, stock, in_stock und move_all noch nicht: fehlende Felder gelten wie null.
 *   ordered    [{key, line_id, order_oe_id, ordnumber, name, url, ordered_at, arrival, total, closed, lines: […]}]
 */
export const basket = ref(null)
export const basketLoading = ref(false)
let loading = 0

// ── Sitzung: Benutzer und Firma ──
// Alles, was dieses Modul hält (Korb, Vermerke, Hinweise), gehört zu einem Benutzer in einer Firma. Abmelden und
// Firmenwechsel laden die Seite nicht neu; deshalb beobachtet das Modul die Sitzung und wirft alles weg, sobald sie wechselt.

/** Zählt hoch, wenn Benutzer oder Firma wechseln; Ansichten räumen ihren eigenen Stand dann auch auf (watch) */
export const partSearchEpoch = ref(0)
let sessionOf = null
let sessionKey = null
let sessionWatcher = null
const keyOf = session => `${session?.user ?? ''}|${session?.client ?? ''}`

/**
 * Bindet das Modul an die Sitzung (oserpStore().session); jede Ansicht der Teilesuche ruft das beim Aufbau auf
 *
 * @param {{user: string, client: string|number}} session reaktive Sitzung des Stores
 */
export function bindPartSearchSession(session) {
    if (!session) return
    sessionOf = session
    if (!sessionWatcher) {
        sessionKey = keyOf(session)
        sessionWatcher = watch(() => keyOf(sessionOf), checkSession, { flush: 'sync' })
    }
    checkSession()
}

/** Hat die Sitzung gewechselt (auch Abmelden und Wiederanmelden), gilt der bisherige Stand nicht mehr */
function checkSession() {
    if (!sessionOf) return
    const key = keyOf(sessionOf)
    if (key === sessionKey) return
    sessionKey = key
    resetPartSearchState()
}

/** Wirft Korb, Vermerke, Hinweise und die Sperren weg; laufende Anfragen verlieren ihr Ergebnis (epoch) */
export function resetPartSearchState() {
    partSearchEpoch.value++
    basket.value = null
    loading = 0
    basketLoading.value = false
    for (const id of Object.keys(portalStates)) delete portalStates[id]
    portalHints.value = []
    portalActive.value = false
    orderActive.value = false
}

/** Heute und die Arbeitstage der nächsten Wochen, wie die Datenbank sie sieht (Wochenenden, Feiertage) */
export const calendar = computed(() => basket.value?.calendar || null)

/** Lädt den Bestellkorb; scheitert mit PartSearchApiError */
export async function loadBasket() {
    checkSession()
    const epoch = partSearchEpoch.value
    basketLoading.value = true
    loading++
    try {
        const next = (await partSearchCall('getPartSearchBasket')).basket || null
        // Hat inzwischen die Sitzung gewechselt, gehört die Antwort zur alten Firma
        if (epoch === partSearchEpoch.value) setBasket(next)
    } finally {
        // Mehrere Ladevorgänge gleichzeitig: die Anzeige endet erst mit dem letzten
        if (epoch === partSearchEpoch.value && --loading === 0) basketLoading.value = false
    }
    return basket.value
}

/**
 * Lädt den Bestellkorb (und damit den Kalender) neu, wenn der Tag der Datenbank nicht mehr der Tag
 * des Browsers ist, etwa weil der Auftrag über Nacht offen blieb. Fehler bleiben still: gerechnet
 * wird dann mit dem alten Stand.
 */
export async function refreshCalendarIfStale() {
    if (!calendar.value || calendar.value.today === iso(new Date())) return
    try { await loadBasket() } catch { /* alter Stand */ }
}

/**
 * Aktion am Bestellkorb; die Antwort bringt den neuen Stand gleich mit
 *
 * @param {number[]} [forget] Zeilen, die mit dieser Aktion ordentlich erledigt sind (bestellt): ihre Vermerke gehen ohne Hinweis weg
 */
async function act(action, data, forget = []) {
    checkSession()
    const epoch = partSearchEpoch.value
    const answer = await partSearchCall(action, data)
    if (epoch !== partSearchEpoch.value) throw new PartSearchSessionChanged()
    forget.forEach(id => delete portalStates[id])
    if (answer.basket) setBasket(answer.basket)
    return answer.result || {}
}

/** Setzt den Stand des Korbs und prüft dabei, welche Vermerke aus dem Lauf im Portal noch gelten */
function setBasket(next) {
    basket.value = next
    reconcilePortalStates(next)
}

/**
 * Übernommenes Teil in den Bestellkorb legen
 *
 * @param {object} line source_id, supplier, parts_id, number, brand, description, qty, price, url, tiers,
 *                      alternatives ([{source_id, supplier, number, brand, price, url, tiers}]), oe_id, orderitem_id, needed_date
 * @returns {Promise<{id: number}>}
 */
export const addToBasket = line => act('addPartSearchBasket', line)
/** Menge (nur ohne Auftragsposition) oder „gebraucht bis“ einer offenen Zeile ändern: {qty?, needed_date?} */
export const updateBasketLine = (id, changes) => act('updatePartSearchBasket', { id, ...changes })
export const removeBasketLine = id => act('deletePartSearchBasket', { id })
/**
 * Zeile auf dasselbe Teil bei einem anderen Lieferanten umstellen: index aus alternatives[].index
 *
 * @param {{source_id: number|null, number: string}} from Quelle und Nummer der Zeile, wie die Oberfläche sie zeigt:
 *        liegt die Zeile nicht mehr so vor (schon umgestellt, doppelter Klick), geschieht nichts
 * @returns {Promise<{id: number, moved?: boolean}>} moved fehlt bei einer älteren Datenbank und gilt dann als true
 */
export const moveBasketLine = (id, index, from) => act('movePartSearchBasket', { id, index, from_source_id: from?.source_id ?? null, from_number: String(from?.number ?? '') })
/**
 * Alle genannten Zeilen auf ihren Vorschlag umstellen (ein Aufruf, eine Transaktion; höchstens 200)
 *
 * @param {number[]} ids Zeilen mit Vorschlag (lines[].suggest)
 * @param {{from_source_id: number|null, to_source_id?: number}} guard from_source_id: nur Zeilen, die noch bei dieser Quelle
 *        liegen; to_source_id: nur Zeilen, deren Vorschlag zu genau dieser Quelle führt
 * @returns {Promise<{moved: number}>}
 */
export const moveBasketSuggested = (ids, guard = {}) => act('movePartSearchBasketSuggested', { ids, ...guard })
/**
 * Offene Zeilen eines Lieferanten bestellen: legt die Lieferantenbestellung an
 *
 * @param {number[]} ids Zeilen
 * @returns {Promise<{type: string, id: number|null, ordnumber: string|null, lines: number, reqdate: string|null}>}
 *          id ist leer, wenn es keine Bestellung gibt (Shop ohne Lieferanten: nur als bestellt vermerkt)
 */
export const orderBasket = ids => act('orderPartSearchBasket', { ids }, ids)
/** Bestellung zurücknehmen: id einer ihrer Zeilen. Antwort: {lines, ordnumber, deleted} */
export const revertBasketOrder = id => act('revertPartSearchBasket', { id })

// ── Termine ──

const iso = date => `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`
const parse = text => { const [y, m, d] = String(text).split('-').map(Number); return new Date(y, m - 1, d) }

/**
 * „Gebraucht bis“: der erste Arbeitstag ab heute + days Kalendertagen
 *
 * @param {number} days 0 = sofort, 1 = morgen, n = in n Tagen
 * @returns {string|null} JJJJ-MM-TT; null, solange der Kalender fehlt
 */
export function neededDate(days) {
    if (!calendar.value) return null
    const target = parse(calendar.value.today)
    target.setDate(target.getDate() + Math.max(0, Math.round(Number(days) || 0)))
    const from = iso(target)
    return calendar.value.workdays.find(day => day >= from) || from
}

/** Kalendertage von heute bis zum Tag (0 = heute, 1 = morgen); null ohne Kalender oder Tag */
export function daysUntil(day) {
    if (!calendar.value || !day) return null
    return Math.round((parse(day) - parse(calendar.value.today)) / 86_400_000)
}

/**
 * Tag als Text: „heute“, „morgen“, sonst Wochentag und Datum („Mo., 28.12.“)
 *
 * @param {string|null} day JJJJ-MM-TT
 * @param {Function} t Übersetzer aus useI18n()
 * @param {string} locale Sprache aus useI18n()
 * @returns {string} leer ohne Tag
 */
export function dayLabel(day, t, locale) {
    if (!day) return ''
    const days = daysUntil(day)
    if (days === 0) return t('PartSearch.day.today')
    if (days === 1) return t('PartSearch.day.tomorrow')
    return new Intl.DateTimeFormat(locale, { weekday: 'short', day: '2-digit', month: '2-digit' }).format(parse(day))
}

/**
 * Menge einer Staffel: nur Zahlen und Texte der Form 12 oder 1.5 zählen (wie in der Datenbank und in PHP), sonst null.
 * Eine Liste oder ein Objekt (etwa [2]) hat keine Menge, auch wenn ihr Text so aussähe.
 */
const tierQty = tier => {
    const qty = tier?.qty
    return (typeof qty === 'number' || typeof qty === 'string') && /^\d+(\.\d+)?$/.test(String(qty)) ? Number(qty) : null
}

// Zahl im Sinn von PHP is_numeric: Vorzeichen, Dezimalpunkt, Exponent, Leerraum außen
const PHP_NUMERIC = /^[ \t\n\r\v\f]*[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?[ \t\n\r\v\f]*$/

/**
 * Gewünschte Menge als Zahl, wie der Server sie für die Suche bereinigt (partSearchQty in PHP): eine Zahl oder ein Text,
 * der eine Zahl ist, kaufmännisch auf ganze Zahlen gerundet (2,5 → 3), mindestens 1, höchstens 9999; alles andere
 * (leer, null, true/false, Listen, Objekte, Text) gilt als 1.
 *
 * @param {*} qty Eingabe
 * @param {boolean} [exact] Menge einer Korbzeile oder Position (Dezimalmengen erlaubt, wie die Datenbank sie rechnet): jede endliche Zahl, nicht gerundet
 */
function wantedQuantity(qty, exact = false) {
    const number = typeof qty === 'number' ? qty : typeof qty === 'string' && PHP_NUMERIC.test(qty) ? Number(qty) : NaN
    if (exact) return Number.isFinite(number) ? number : 1
    if (Number.isNaN(number)) return 1
    return Math.min(9999, Math.max(1, Math.sign(number) * Math.round(Math.abs(number))))
}

/**
 * Wann eine Menge da ist: die Staffeln mit bekanntem Ankunftstag der Reihe nach (nach Ankunft, dann
 * Reihenfolge), bis die Menge beisammen ist — dieselbe Rechnung wie part_search_qty_arrival_lxcars in
 * der Datenbank. Eine Staffel ohne Mengenangabe oder mit „mehr als“ reicht für jede Menge.
 *
 * @param {{arrival: string|null, qty?: number, more?: boolean}[]} tiers Staffeln aus der Suche
 * @param {number} qty gewünschte Menge (wie wantedQuantity)
 * @param {boolean} [exact] Menge einer Korbzeile: nicht runden
 * @returns {string|null} JJJJ-MM-TT; null, wenn keine Staffel einen Tag nennt oder die Menge durch die Staffeln nicht gedeckt ist
 */
export function arrivalForQty(tiers, qty, exact = false) {
    const wanted = wantedQuantity(qty, exact)
    let sum = 0
    for (const tier of (tiers || []).filter(tier => tier?.arrival).sort((a, b) => a.arrival.localeCompare(b.arrival))) {
        const amount = tierQty(tier)
        sum += amount ?? 0
        if (amount === null || tier.more || sum >= wanted) return tier.arrival
    }
    return null
}

/**
 * Bekannte lieferbare Menge eines Angebots: die Summe der Staffelmengen (wie part_search_tiers_stock_lxcars).
 *
 * @returns {number|null} null: keine Staffel, oder eine Staffel nennt keine Menge bzw. „mehr als“
 */
export function tiersStock(tiers) {
    const list = Array.isArray(tiers) ? tiers : []
    if (!list.length || list.some(tier => tierQty(tier) === null || tier.more)) return null
    return list.reduce((sum, tier) => sum + tierQty(tier), 0)
}

/**
 * Ankunft eines Angebots für eine Menge
 *
 * @param {object} offer Angebot (tiers, arrival)
 * @param {number} qty gewünschte Menge (wie wantedQuantity)
 * @param {boolean} [exact] Menge einer Korbzeile (Dezimalmengen erlaubt): nicht runden
 * @returns {{arrival: string|null, short: boolean, stock: number|null}} short heisst wie auf dem Server und in der Datenbank:
 *          die bekannte lieferbare Menge (stock) ist kleiner als die gewünschte — unabhängig davon, ob eine Staffel
 *          einen Ankunftstag hat. arrival: die Staffeln mit Ankunftstag der Reihe nach, bis die Menge beisammen ist;
 *          ohne Staffel mit Ankunftstag die Ankunft des Angebots. Es kann also arrival === null bei short === false
 *          vorkommen (Ankunft unbekannt, Menge nicht als zu klein bekannt).
 */
export function offerArrival(offer, qty, exact = false) {
    const tiers = Array.isArray(offer?.tiers) ? offer.tiers : []
    const stock = tiersStock(tiers)
    const wanted = wantedQuantity(qty, exact)
    const arrival = tiers.some(tier => tier?.arrival) ? arrivalForQty(tiers, wanted, true) : (offer?.arrival || null)
    return { arrival, short: stock !== null && stock < wanted, stock }
}

/**
 * Rundet wie die Datenbank (numeric: kaufmännisch, bei genau .5 weg von null); Gleitkommarauschen (2,675 × 100 = 267,49999…) zählt nicht
 *
 * @param {number} value Zahl
 * @param {number} [digits] Nachkommastellen (2 = Cent)
 */
export function roundTo(value, digits = 2) {
    const factor = 10 ** digits
    const scaled = Number((Math.abs(Number(value) || 0) * factor).toPrecision(12))
    return (Number(value) < 0 ? -1 : 1) * Math.round(scaled) / factor
}
/** Auf Cent (Anzeige, Summen) und auf fünf Stellen (Einzelpreise im Korb und bei den Ausweichmöglichkeiten, wie die Spalte price) */
export const roundCent = value => roundTo(value, 2)
export const roundFine = value => roundTo(value, 5)

/** Teilenummer zum Vergleichen: Groß, ohne Leer- und Sonderzeichen */
export const normalizeNumber = number => String(number || '').toUpperCase().replace(/[^A-Z0-9]/g, '')

/** Adresse nur, wenn sie mit http:// oder https:// beginnt (sonst leer): nie ein javascript:- oder data:-Verweis */
export function safeUrl(url) {
    try {
        const parsed = new URL(String(url ?? '').trim())
        return ['http:', 'https:'].includes(parsed.protocol) ? parsed.href : ''
    } catch {
        return ''
    }
}

// ── Vermerke aus dem Lauf im Portal ──

// Zustände, die eine Zeile vor dem nächsten Lauf im Portal schützen: sie liegen — vielleicht — schon im Warenkorb
export const IN_PORTAL = ['added', 'in_cart', 'unconfirmed']

/**
 * Vermerke je Zeile (id) aus dem letzten Lauf im Portal: {status, qty, wanted, supplier, name, url, number, norm, group, line_qty}.
 * status wie in fillCartInBrowser (dazu 'waiting' und 'working' während des Laufs); qty: abweichend eingelegte Menge;
 * wanted: gewünschte Menge der zusammengefassten Zeilen. Sie leben hier im Modul und überstehen das Schließen des
 * Dialogs und den Wechsel zwischen Auftrag und Seite (nicht das Neuladen der Seite: dann prüft die Erweiterung den
 * Warenkorb des Portals). Ein Vermerk gilt nur, solange Lieferant, Nummer und Menge der Zeile dieselben sind.
 */
export const portalStates = reactive({})
/** Bleibende Hinweise, wenn eine Zeile im Warenkorb des Portals liegt, aber im Korb nicht mehr so steht: [{key, kind: 'remove'|'qty', number, qty, name, url}] */
export const portalHints = ref([])
/** Läuft gerade ein Lauf im Portal (in irgendeinem Fenster)? Dann ist ein zweiter gesperrt. */
export const portalActive = ref(false)
/** Vom Klick auf „Bestellen“ bis zum Ende des Vorgangs (Rückfragen, Lauf im Portal, Bestellung): in allen Ansichten läuft höchstens ein Bestellvorgang */
export const orderActive = ref(false)
let hintCounter = 0

/** Vermerk einer Zeile setzen; supplier ist der Lieferantenblock, line seine Zeile */
export function setPortalState(supplier, line, status, qty, wanted) {
    checkSession()
    portalStates[line.id] = {
        status, qty, wanted, supplier: supplier.key, name: supplier.name, url: supplier.url, number: line.number,
        norm: normalizeNumber(line.number), group: groupOf(supplier, line), line_qty: Number(line.qty),
    }
}

export const dropPortalStates = ids => ids.forEach(id => delete portalStates[id])
export const closePortalHint = key => { portalHints.value = portalHints.value.filter(hint => hint.key !== key) }

/**
 * Wirft Vermerke weg, deren Zeile nicht mehr dieselbe ist (anderer Lieferant, andere Nummer, entfernt).
 * Lag die Zeile im Warenkorb des Portals, bleibt ein Hinweis, dort nachzuarbeiten (je Teil und Lieferant einmal).
 * Ändert sich nur die Menge einer Zeile, die im Portal liegt, bleibt ihr Vermerk samt Portalmenge stehen: der Hinweis
 * ergibt sich aus dem Vergleich von Korbmenge und Portalmenge und verschwindet, sobald beide gleich sind.
 */
export function reconcilePortalStates(current = basket.value) {
    checkSession()
    if (!current) return
    const lines = new Map()
    const sums = new Map()
    for (const supplier of current.suppliers || []) {
        for (const line of supplier.lines || []) {
            lines.set(Number(line.id), { supplier, line })
            const group = groupOf(supplier, line)
            sums.set(group, (sums.get(group) || 0) + Number(line.qty))
        }
    }
    // lost: Zeile weg oder eine andere; resized: dieselbe Zeile im Portal mit geänderter Korbmenge (der Vermerk bleibt)
    const touched = []
    for (const [id, state] of Object.entries(portalStates)) {
        const hit = lines.get(Number(id))
        const sameLine = hit && hit.supplier.key === state.supplier && normalizeNumber(hit.line.number) === state.norm
        if (sameLine && Number(hit.line.qty) === state.line_qty) continue
        const portalQty = state.qty ?? state.wanted ?? state.line_qty
        if (sameLine && IN_PORTAL.includes(state.status)) {
            state.line_qty = Number(hit.line.qty)
            touched.push({ state, kind: 'qty', qty: portalQty })
            continue
        }
        delete portalStates[id]
        if (IN_PORTAL.includes(state.status)) touched.push({ state, kind: 'remove', qty: portalQty })
    }
    const seen = new Set()
    let hints = portalHints.value
    for (const { state, kind, qty } of touched) {
        if (seen.has(state.group)) continue
        seen.add(state.group)
        // Liegt von diesem Teil noch eine andere Zeile im Warenkorb, ist die Menge dort nur zu groß
        const rest = kind === 'remove' && Object.values(portalStates).some(other => other.group === state.group && IN_PORTAL.includes(other.status))
        // Je Teil und Lieferant bleibt ein Hinweis: der neueste ersetzt den älteren
        hints = [...hints.filter(hint => hint.group !== state.group), {
            key: ++hintCounter, group: state.group, kind: kind === 'qty' || rest ? 'qty' : 'remove', number: state.number, qty, name: state.name, url: safeUrl(state.url),
        }]
    }
    // Ein Hinweis erledigt sich, wenn der Korb wieder genau die Menge nennt, die im Warenkorb des Portals liegt
    // Die Art folgt dem Korb: liegt das Teil (wieder) mit anderer Menge im Korb, heißt der Handgriff „anpassen“;
    // liegt es nicht mehr darin, „herausnehmen“ (auch wenn der Hinweis zwischendurch „anpassen“ lautete)
    hints = hints.map(hint => {
        const kind = sums.get(hint.group) > 0 ? 'qty' : 'remove'
        return hint.kind === kind ? hint : { ...hint, kind }
    })
    hints = hints.filter(hint => sums.get(hint.group) !== Number(hint.qty))
    if (hints.length !== portalHints.value.length || hints.some((hint, i) => hint !== portalHints.value[i])) portalHints.value = hints
}

/** Teil beim Lieferanten: Lieferantenschlüssel, Nummer und Marke (wie im Vermerk) */
const groupOf = (supplier, line) => `${supplier.key}|${normalizeNumber(line.number)}|${normalizeNumber(line.brand)}`

// ── Warenkorb im Portal ──

let cartCounter = 0

// So lange wartet die Oberfläche nach „Abbrechen“ auf das Schlussergebnis der Erweiterung (sie meldet es spätestens nach etwa 15 Sekunden)
const CANCEL_WAIT = 16_000

/**
 * Lässt die Erweiterung Teile im Portal des Lieferanten in den Warenkorb legen —
 * im Browser des Benutzers, in dem er im Portal angemeldet ist. Die Erweiterung
 * öffnet dafür einen Tab, sucht jede Nummer, trägt die Menge ein und drückt „In
 * den Warenkorb“. Zum Schluss zeigt sie den Warenkorb. Kasse und Bestellen
 * drückt sie nie: abgeschickt wird die Bestellung vom Benutzer selbst.
 *
 * @param {{url: string, lines: {id: number, number: string, brand: string, qty: number}[]}} job
 *        url: Adresse des Portals (suppliers[].url). Jede Zeile ist ein Druck auf den Knopf des Portals:
 *        derselbe Artikel gehört mit der Summe der Mengen in EINE Zeile.
 * @param {(progress: {line: number, status: string}) => void} [onProgress] je Zeile: 'working', danach ihr Ergebnis
 * @returns {{promise: Promise<{ok: boolean, status: string, lines: {id: number, status: string, qty?: number}[]}>, cancel: Function}}
 *          status: 'ok' | 'portal_login' (im Portal ist niemand angemeldet oder die Sitzung lief ab; der Tab steht zum Anmelden bereit)
 *                  | 'search_field_missing' | 'browser_error'
 *                  | 'cancelled' (abgebrochen; lines sind die bis dahin erreichten Zeilen, bei einer älteren Erweiterung leer)
 *          lines[].status: 'added' (im Warenkorb) | 'in_cart' (lag vor dem Lauf schon im Warenkorb; nichts gesucht, nichts gedrückt)
 *                  | 'not_found' (Nummer nicht in der Trefferliste) | 'no_cart_button'
 *                  | 'ambiguous' (mehrere passende Zeilen) | 'unconfirmed' (gedrückt, aber das Portal hat nicht erkennbar reagiert)
 *                  | 'quantity' (Menge passt nicht ins Mengenfeld; nichts gedrückt) | 'skipped' (nicht mehr versucht);
 *                  qty: in den Warenkorb gelegte Menge, wenn sie von der gewünschten abweicht
 *          Das Versprechen wird bei „Abbrechen“ aufgelöst (status 'cancelled'), nicht abgelehnt.
 *          Scheitert mit PartSearchBrowserError: extension_missing, extension_old, timeout (davor ging ein cancel_cart
 *          an die Erweiterung), browser_error
 *          cancel() schickt cancel_cart und wartet bis zu 16 Sekunden auf das Schlussergebnis der Erweiterung.
 */
export function fillCartInBrowser(job, onProgress) {
    const id = `c${Date.now()}-${++cartCounter}`
    const post = message => window.postMessage({ from: 'oserp-page', ...message }, window.location.origin)
    let listener = null
    let timer = null
    let cancelTimer = null
    let cancelled = false
    let done = null
    const promise = (async () => {
        watchExtension()
        for (let i = 0; i < 8 && !extension.ready && !cancelled; i++) await new Promise(resolve => setTimeout(resolve, 100))
        if (cancelled) return { ok: false, status: 'cancelled', lines: [] }
        if (!extension.ready) throw new PartSearchBrowserError('extension_missing')
        if (!extension.cart || extensionOutdated()) throw new PartSearchBrowserError('extension_old')
        return await new Promise((resolve, reject) => {
            done = resolve
            if (cancelled) return resolve({ ok: false, status: 'cancelled', lines: [] })
            listener = event => {
                if (event.source !== window || event.origin !== window.location.origin || event.data?.from !== 'oserp-extension' || event.data.id !== id) return
                if (event.data.type === 'cart_progress') onProgress?.({ line: event.data.line, status: String(event.data.status || '') })
                if (event.data.type === 'carted') {
                    const result = event.data.result
                    if (!result || typeof result !== 'object') reject(new PartSearchBrowserError('browser_error'))
                    else resolve({ ok: !!result.ok, status: String(result.status || (result.ok ? 'ok' : 'browser_error')), lines: Array.isArray(result.lines) ? result.lines : [] })
                }
            }
            window.addEventListener('message', listener)
            // Die Erweiterung gibt von selbst auf; das hier greift nur, wenn sie mittendrin verschwindet.
            // Vor dem Aufgeben bekommt sie den Abbruch, damit sie nicht allein weiterdrückt.
            timer = setTimeout(() => {
                post({ type: 'cancel_cart', id })
                reject(new PartSearchBrowserError('timeout'))
            }, 30_000 + job.lines.length * 50_000)
            post({ type: 'cart', id, job: { url: job.url, lines: job.lines.map(line => ({ id: line.id, number: String(line.number || ''), brand: String(line.brand || ''), qty: Number(line.qty) })) } })
        }).finally(() => {
            window.removeEventListener('message', listener)
            clearTimeout(timer)
            clearTimeout(cancelTimer)
        })
    })()
    return {
        promise,
        cancel() {
            if (cancelled) return
            cancelled = true
            post({ type: 'cancel_cart', id })
            clearTimeout(timer)
            // Kommt nichts mehr (ältere Erweiterung), gilt der Abbruch ohne Zeilen
            if (done) cancelTimer = setTimeout(() => done({ ok: false, status: 'cancelled', lines: [] }), CANCEL_WAIT)
        },
    }
}
