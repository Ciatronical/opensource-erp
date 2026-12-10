// src/features/immo/composables/useMoney.js

import { computed, ref } from 'vue'
import { immoStore } from '../stores/immo.store.js'
import * as toast from '@/core/utils/toasts.js'
import i18n from '@/i18n/index.js'
import { catLabel } from './useImmoCatalog.js'
import { formatDate } from './useImmoFormat.js'

/**
 * Gemeinsame Helfer der Geld-Oberfläche (Sollstellung, Bank, Mietkonten, Mahnwesen, Gewinn)
 */

/** Datum als JJJJ-MM-TT (lokale Zeit, ohne Zeitzonensprung) */
export function isoDate(d) {
    const x = d instanceof Date ? d : new Date(d)
    return `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, '0')}-${String(x.getDate()).padStart(2, '0')}`
}
export const todayIso = () => isoDate(new Date())
export const yearStart = (year) => `${year}-01-01`
export const yearEnd = (year) => `${year}-12-31`
export function monthStart(iso) { return `${String(iso).slice(0, 7)}-01` }
export function monthEnd(iso) {
    const [y, m] = String(iso).slice(0, 7).split('-').map(Number)
    return isoDate(new Date(y, m, 0))
}
export function addMonths(iso, n) {
    const [y, m] = String(iso).slice(0, 7).split('-').map(Number)
    return isoDate(new Date(y, m - 1 + n, 1))
}
/** "2026-12" für Monatsfelder */
export const monthKey = (iso) => String(iso).slice(0, 7)

/** Zahl aus Eingabe (Komma oder Punkt), sonst null */
export function parseAmount(v) {
    if (v === null || v === undefined || v === '') return null
    const n = Number(String(v).replace(/\s/g, '').replace(',', '.'))
    return Number.isFinite(n) ? n : null
}
export const round2 = (n) => Math.round((Number(n) + Number.EPSILON) * 100) / 100

/** Eigentümerwahl des Moduls (der Eigentümer im Modulkopf) */
export function useMoneyOwner() {
    const store = immoStore()
    const owner_id = computed(() => store.owner_id)
    const owners = ref([])
    const owners_loading = ref(false)
    async function loadOwners() {
        if (owners.value.length || owners_loading.value) return
        owners_loading.value = true
        try {
            owners.value = (await store.immoCall('entityLookup', { entity: 'owners_immo', q: '', limit: 50 })).items || []
        } catch { /* Auswahl bleibt leer */ } finally {
            owners_loading.value = false
        }
    }
    return { store, owner_id, owners, owners_loading, loadOwners, choose: (id) => store.setOwner(id) }
}

/** Aufruf mit Ladezustand; Fehler erscheinen als Einblendung, der Rückgabewert ist null */
export function useMoneyRun() {
    const store = immoStore()
    const busy = ref(false)
    async function run(fn, payload = {}, ok_text = '') {
        busy.value = true
        try {
            const res = await store.immoCall(fn, payload)
            if (ok_text) toast.success(ok_text)
            return res
        } catch (e) {
            store.showError(e)
            return null
        } finally {
            busy.value = false
        }
    }
    return { store, busy, run }
}

/** Lesender Aufruf mit Lade-, Fehler- und Leerzustand */
export function useMoneyLoad(fn, payload) {
    const store = immoStore()
    const data = ref(null)
    const loading = ref(false)
    const error = ref(null)
    const missing = ref(false)
    let seq = 0
    async function load(extra = {}) {
        const mine = ++seq
        loading.value = true
        error.value = null
        missing.value = false
        try {
            const p = typeof payload === 'function' ? payload() : payload
            const res = await store.immoCall(fn, { ...p, ...extra })
            if (mine === seq) data.value = res
            return res
        } catch (e) {
            if (mine === seq) {
                if (e.isMissing) missing.value = true
                else error.value = e
                data.value = null
            }
            return null
        } finally {
            if (mine === seq) loading.value = false
        }
    }
    return { data, loading, error, missing, load }
}

/** Farbname der Ampel aus dem Gewinn-Ergebnis (green/amber/red) für Vuetify-Farbvariablen */
export function lightColor(light) {
    return { green: 'success', amber: 'warning', red: 'error' }[light] || 'primary'
}

function currentLocale() {
    const l = i18n.global.locale
    return (typeof l === 'string' ? l : l?.value) || 'de'
}

/** Leistungszeitraum lesbar: "Dezember 2026", über mehrere Monate "Sep. 2026 – Dez. 2026", sonst Datumsbereich */
export function periodLabel(from, to) {
    if (!from) return ''
    const a = new Date(String(from).slice(0, 10) + 'T00:00:00')
    const b = to ? new Date(String(to).slice(0, 10) + 'T00:00:00') : a
    const month = (d, style) => new Intl.DateTimeFormat(currentLocale(), { month: style, year: 'numeric' }).format(d)
    const first = a.getDate() === 1
    const last = b.getDate() === new Date(b.getFullYear(), b.getMonth() + 1, 0).getDate()
    if (!first || !last) return `${formatDate(from)} – ${formatDate(to || from)}`
    if (a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth()) return month(a, 'long')
    return `${month(a, 'short')} – ${month(b, 'short')}`
}

/** Bezeichnung einer Forderungsart (Miete, Vorauszahlung, Guthaben …): eigene Übersetzung, sonst Katalog der Datenbank */
export function kindLabel(kind) {
    const key = `immo.money.kind.${kind}`
    return i18n.global.te(key) ? i18n.global.t(key) : catLabel('charge_kinds_immo', kind, kind)
}
