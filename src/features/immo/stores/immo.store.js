// src/features/immo/stores/immo.store.js

import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import axios from 'axios'
import i18n from '@/i18n/index.js'
import * as toast from '@/core/utils/toasts.js'

/**
 * Fehler eines Aufrufs der Immoabrechnung
 *
 * code: IMMO_*-Code (für vue-i18n, Schlüssel immo.error.<CODE>)
 * params: Einzelheiten der Datenbank; params.field bzw. params.fields = Feldfehler
 * message: deutscher Standardtext des Servers (Rückfall)
 */
export class ImmoError extends Error {
    constructor(code, message, params = {}) {
        super(message || code)
        this.name = 'ImmoError'
        this.code = code
        this.params = params || {}
    }

    /** Feldfehler als Objekt { spalte: IMMO_CODE } */
    get fields() {
        const p = this.params || {}
        if (p.fields && typeof p.fields === 'object') return p.fields
        if (p.field) return { [p.field]: this.code }
        return {}
    }

    /** Fehlt die Funktion im Server (noch nicht gebautes Fachpaket)? */
    get isMissing() {
        return ['IMMO_NOT_IMPLEMENTED', 'IMMO_FUNCTION_UNKNOWN'].includes(this.code)
    }
}

/**
 * Zustand der Erweiterung „Immoabrechnung“
 *
 * Einziger Weg zur API: immoCall / immoBatch. Boot-Daten (Rechte, Einstellungen,
 * Kataloge, Entitätsverzeichnis, Zähler) und Metadaten je Tabelle werden hier
 * einmal geladen und von allen Ansichten gemeinsam benutzt.
 */
export const immoStore = defineStore('immoStore', () => {
    const boot = ref(null)
    const booting = ref(false)
    const boot_error = ref(null)
    const meta_cache = ref({})            // entity -> { version, meta, options, access }
    const meta_pending = {}
    const profit_badge = ref({ state: 'idle', data: null })   // idle | loading | ready | empty | error
    // Die Firma ist der einzige Vermieter: die Oberfläche kennt keine Eigentümerwahl. Intern hängen die Geldflüsse an einem
    // Eigentümer-Datensatz; den liefert der Server mit den Boot-Daten (company_owner_id), hier steht er nur zum Durchreichen.
    const owner_id = ref(null)
    const house_cache = ref({})          // Haus-ID → zuletzt geladene Kartendaten (damit das Haus beim Öffnen sofort groß erscheint)

    // ───────── Aufruf ─────────

    /**
     * Ruft eine Aktion der Erlaubnisliste auf
     *
     * @param {string} fn - Aktionsname (z. B. 'entityList')
     * @param {Object} payload
     * @param {Object} opts - { toast: true } zeigt Fehler als Einblendung
     * @return {Promise<Object>} results der Antwort
     * @throws {ImmoError}
     */
    async function immoCall(fn, payload = {}, opts = {}) {
        // entityLookup nimmt höchstens 100 Schlüssel je Aufruf: längere Listen in Stücken abfragen und die Treffer zusammenführen
        if (fn === 'entityLookup' && Array.isArray(payload.ids) && payload.ids.length > 100) {
            const parts = []
            for (let i = 0; i < payload.ids.length; i += 100) parts.push(immoCall(fn, { ...payload, ids: payload.ids.slice(i, i + 100) }, opts))
            const results = await Promise.all(parts)
            return { ...results[0], items: results.flatMap(r => r.items || []) }
        }
        let data
        try {
            const response = await axios.post('/api/immo/', { action: 'immoCall', fn, payload })
            data = response.data
        } catch (e) {
            const err = toError(e?.response?.data, e)
            if (opts.toast) showError(err)
            throw err
        }
        if (!data?.success) {
            const err = toError(data)
            if (opts.toast) showError(err)
            throw err
        }
        return data.payload?.results ?? {}
    }

    /**
     * Mehrere lesende Aufrufe in einer Anfrage (Alles oder nichts, höchstens 50)
     *
     * @param {Array<{fn: string, payload?: Object}>} calls
     * @return {Promise<Object[]>} results je Aufruf in der Reihenfolge
     */
    async function immoBatch(calls, opts = {}) {
        let data
        try {
            const response = await axios.post('/api/immo/', {
                action: 'immoBatch',
                calls: calls.map(c => ({ fn: c.fn, payload: c.payload || {} })),
            })
            data = response.data
        } catch (e) {
            const err = toError(e?.response?.data, e)
            if (opts.toast) showError(err)
            throw err
        }
        if (!data?.success) {
            const err = toError(data)
            if (opts.toast) showError(err)
            throw err
        }
        return data.payload?.results ?? []
    }

    function toError(data, original) {
        const code = data?.text || (original ? 'IMMO_NETWORK' : 'IMMO_INTERNAL')
        const payload = data?.payload && typeof data.payload === 'object' ? data.payload : {}
        return new ImmoError(code, payload.message || original?.message || '', payload.params || {})
    }

    /** Übersetzter Text zu einem Fehler: immo.error.<CODE>, sonst Text des Servers */
    function errorText(err) {
        const code = err?.code || ''
        const key = `immo.error.${code}`
        if (code && i18n.global.te(key)) return i18n.global.t(key, err.params || {})
        return err?.message || code || i18n.global.t('immo.error.IMMO_INTERNAL')
    }

    function showError(err) {
        toast.error(errorText(err))
    }

    /** Fehlertext je Feld (für das Formular) */
    function fieldErrors(err) {
        const out = {}
        const fields = err?.fields || {}
        for (const name in fields) {
            const code = typeof fields[name] === 'string' ? fields[name] : 'IMMO_PARAM'
            const key = `immo.error.${code}`
            out[name] = i18n.global.te(key) ? i18n.global.t(key) : code
        }
        return out
    }

    // ───────── Boot ─────────

    /** Lädt Rechte, Einstellungen, Kataloge, Entitätsverzeichnis und Zähler (einmal; force = neu) */
    async function loadBoot(force = false) {
        if (boot.value && !force) return boot.value
        if (booting.value) return waitBoot()
        booting.value = true
        boot_error.value = null
        try {
            boot.value = await immoCall('boot', { with_entities: true, slim: true })
            owner_id.value = Number(boot.value?.company_owner_id) || null
            if (!owner_id.value) {
                try { owner_id.value = Number((await immoCall('immo_api_company_owner_ensure', {})).owner_id) || null } catch { /* ohne Schreibrecht bleibt es leer */ }
            }
            loadProfitBadge(true)
        } catch (e) {
            boot_error.value = e
            throw e
        } finally {
            booting.value = false
        }
        return boot.value
    }

    function waitBoot() {
        return new Promise((resolve, reject) => {
            const timer = setInterval(() => {
                if (!booting.value) {
                    clearInterval(timer)
                    boot.value ? resolve(boot.value) : reject(boot_error.value)
                }
            }, 50)
        })
    }

    /** Nur die Zähler (Dashboard, Kopfzeile) neu holen */
    async function refreshCounters() {
        const fresh = await immoCall('boot', { slim: true })
        if (boot.value) boot.value.counters = fresh.counters
        return fresh.counters
    }

    const actions = computed(() => new Set(boot.value?.permissions?.actions || []))
    const settings = computed(() => boot.value?.settings || {})
    const counters = computed(() => boot.value?.counters || {})
    const areas = computed(() => boot.value?.areas || [])
    const entities = computed(() => boot.value?.entities || [])
    const catalogs = computed(() => boot.value?.catalogs || {})

    /**
     * Stößt einen eingereihten KI-Auftrag sofort an (sonst wartet er auf den nächsten Lauf des Hintergrunddiensts)
     * @param {number} job_id Auftrag aus der Warteschlange
     * @return {Promise<Object>} { started, reason }
     */
    async function immoAiRun(job_id) {
        const response = await axios.post('/api/immo/', { action: 'immoAiRun', job_id })
        if (!response.data?.success) throw toError(response.data)
        return response.data.payload?.results ?? {}
    }

    /** Darf der Benutzer die Aktion (z. B. 'masterdata.write')? */
    function can(action) {
        return actions.value.has(action)
    }

    /** Eintrag des Entitätsverzeichnisses zu einer Tabelle */
    function entityInfo(entity) {
        return entities.value.find(e => e.entity === entity) || null
    }

    /** Kinder einer Tabelle laut Verzeichnis */
    function childEntities(parent) {
        return entities.value.filter(e => e.parent === parent)
    }

    /** Auswahlwerte eines Katalogs aus den Boot-Daten ([{value,label,active}]) */
    function catalogOptions(table) {
        return catalogs.value[table] || meta_cache.value[table]?.options?.[table] || []
    }

    // ───────── Metadaten ─────────

    /**
     * Metadaten einer Tabelle (Spalten, Prüfungen, Kinder, Katalogoptionen) – mit Versionskennung
     * zwischengespeichert; Optionen und Zugriff kommen bei jedem Aufruf frisch.
     */
    async function metaEntity(entity, force = false) {
        const cached = meta_cache.value[entity]
        if (cached && !force && cached.fresh_at && Date.now() - cached.fresh_at < 60000) return cached
        if (meta_pending[entity]) return meta_pending[entity]
        meta_pending[entity] = (async () => {
            try {
                const res = await immoCall('metaEntity', { entity, known_version: cached?.version })
                const next = res.unchanged && cached
                    ? { ...cached, access: res.access, options: res.options || cached.options }
                    : { version: res.version, meta: res.meta, access: res.access, options: res.options || {} }
                next.fresh_at = Date.now()
                meta_cache.value = { ...meta_cache.value, [entity]: next }
                return next
            } finally {
                delete meta_pending[entity]
            }
        })()
        return meta_pending[entity]
    }

    // ───────── Gewinn-Anzeige ─────────

    /**
     * Gewinn-Anzeige (A17): ruft getImmoProfitBadge, bei fehlender Funktion oder Fehler Leerzustand
     */
    function setOwner(id) {
        owner_id.value = id ? Number(id) : null
        return loadProfitBadge(true)
    }

    async function loadProfitBadge(force = false) {
        if (!force && ['loading', 'ready'].includes(profit_badge.value.state)) return profit_badge.value
        if (!owner_id.value) {
            profit_badge.value = { state: 'no_owner', data: null }
            return profit_badge.value
        }
        profit_badge.value = { state: 'loading', data: null }
        const names = ['immo_api_profit_badge', 'getImmoProfitBadge']
        for (const fn of names) {
            try {
                const data = await immoCall(fn, { owner_id: owner_id.value, year: new Date().getFullYear() })
                profit_badge.value = { state: 'ready', data }
                return profit_badge.value
            } catch (e) {
                if (e.code === 'IMMO_FUNCTION_UNKNOWN') continue
                profit_badge.value = { state: e.isMissing ? 'empty' : 'error', data: null, error: e }
                return profit_badge.value
            }
        }
        profit_badge.value = { state: 'empty', data: null }
        return profit_badge.value
    }

    return {
        boot, booting, boot_error, meta_cache, profit_badge, owner_id, house_cache,
        actions, settings, counters, areas, entities, catalogs,
        immoCall, immoBatch, immoAiRun, errorText, showError, fieldErrors,
        loadBoot, refreshCounters, can, entityInfo, childEntities, catalogOptions,
        metaEntity, loadProfitBadge, setOwner,
    }
})
