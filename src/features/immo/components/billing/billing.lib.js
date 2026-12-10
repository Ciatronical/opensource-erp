// src/features/immo/components/billing/billing.lib.js
// Kleine Helfer der Abrechnungs-Bildschirme: Aufruf mit "Funktion fehlt"-Behandlung, Ampelfarben, Sprungziele zu Befunden.
// Keine Fachlogik: gerechnet, geprüft und entschieden wird in der Datenbank; hier wird nur zugeordnet, wie etwas angezeigt wird.
import { reactive } from 'vue'
import { immoStore } from '../../stores/immo.store.js'

/** Fehlt die Funktion in der Datenbank (ältere Fassung des Fachpakets)? */
export const isMissing = (e) => !!e?.isMissing || e?.code === 'IMMO_FUNCTION_UNKNOWN' || e?.code === 'IMMO_NOT_IMPLEMENTED'

/** Aufruf, der eine fehlende Funktion nicht als Fehler behandelt: { data, missing, error } */
export async function optional(fn, payload = {}) {
    try {
        return { data: await immoStore().immoCall(fn, payload), missing: false, error: null }
    } catch (e) {
        return { data: null, missing: isMissing(e), error: isMissing(e) ? null : e }
    }
}

/** Vuetify-Farbe zur Ampel der Fristenliste (red, yellow, green, done) */
export const AMPEL_COLOR = { red: 'error', yellow: 'warning', green: 'success', done: 'success' }
export const AMPEL_ICON = { red: 'mdi-alert-circle', yellow: 'mdi-clock-alert-outline', green: 'mdi-check-circle-outline', done: 'mdi-check-all' }

/** Ältere Fassung des Cockpits kennt "light" (ok soon overdue late unknown done none); auf die Ampel der Fristenliste abbilden */
export function lightToAmpel(light) {
    return { red: 'red', yellow: 'yellow', green: 'green', overdue: 'red', late: 'red', soon: 'yellow', unknown: 'yellow', ok: 'green', done: 'done' }[light] || 'green'
}

/** Farbe zur Schwere eines Befunds (blocking, warning, info) */
export const SEVERITY_COLOR = { blocking: 'error', warning: 'warning', info: 'info' }
export const SEVERITY_ICON = { blocking: 'mdi-hand-back-left', warning: 'mdi-alert-outline', info: 'mdi-information-outline' }

/** Tage bis zu einem Datum (nur für die Anzeige der Resttage) */
export function daysUntil(iso) {
    if (!iso) return null
    const d = new Date(String(iso).slice(0, 10) + 'T00:00:00')
    const n = new Date(); n.setHours(0, 0, 0, 0)
    return Math.round((d - n) / 86400000)
}

/** Aus den Antworten der API: Art der Sache (Server) -> Tabelle für immoEntityRoute */
const TABLE = { building: 'buildings_immo', unit: 'units_immo', contract: 'contracts_immo', meter_point: 'meter_points_immo', plot: 'plots_immo', owner: 'owners_immo', party: 'parties_immo', document: 'documents_immo' }
export const tableOf = (type) => TABLE[type] || type

/**
 * Sprungziel zu einem Punkt der Vollständigkeitsprüfung oder einem Befund: { route } oder { step } (Schritt dieses Arbeitsplatzes) oder null.
 * Die Datenbank liefert die Kennungen (meter_point_id, contract_id …); die Oberfläche macht daraus einen Route-Namen.
 */
export function precheckTarget(item) {
    if (item.clarification_id) return { route: { name: 'immo-clarifications' }, icon: 'mdi-help-circle-outline', label: 'immo.bill.go.clarification' }
    if (item.meter_point_id) return { route: { name: 'immo-meter-point', params: { id: String(item.meter_point_id) } }, icon: 'mdi-counter', label: 'immo.bill.go.meter' }
    if (item.contract_id) return { route: { name: 'immo-contract', params: { id: String(item.contract_id) } }, icon: 'mdi-file-sign', label: 'immo.bill.go.contract' }
    if (item.unit_id) return { route: { name: 'immo-unit', params: { id: String(item.unit_id) } }, icon: 'mdi-door', label: 'immo.bill.go.unit' }
    if (item.cost_item_id) return { step: 'costs', cost_item_id: item.cost_item_id, icon: 'mdi-receipt-text-outline', label: 'immo.bill.go.cost_item' }
    if (item.code === 'COST-TYPE-MISSING') return { step: 'costs', cost_type_code: item.cost_type_code, icon: 'mdi-plus', label: 'immo.bill.go.add_cost' }
    if (item.building_id) return { route: { name: 'immo-building', params: { id: String(item.building_id) } }, icon: 'mdi-home-city-outline', label: 'immo.bill.go.building' }
    return null
}

/** Sprungziel zu einem Befund der Rechtsprüfung */
export function findingTarget(f) {
    const d = f.details || {}
    if (f.area_code === 'clarification' || d.topic_code) return { route: { name: 'immo-clarifications' }, icon: 'mdi-help-circle-outline', label: 'immo.bill.go.clarification' }
    if (d.entity_type && d.entity_id && TABLE[d.entity_type]) return { route: { name: tableRoute(d.entity_type), params: { id: String(d.entity_id) } }, icon: 'mdi-arrow-right', label: 'immo.bill.go.open' }
    return null
}
function tableRoute(type) {
    return { building: 'immo-building', unit: 'immo-unit', contract: 'immo-contract', meter_point: 'immo-meter-point', plot: 'immo-plot', owner: 'immo-owner', party: 'immo-party', document: 'immo-document' }[type]
}

/** Jahre für die Auswahl: laufendes Jahr und die vier davor */
export function yearChoices(n = 5) {
    const y = new Date().getFullYear()
    return Array.from({ length: n }, (_, i) => y - i)
}

/** Statuswerte der Abrechnung und Empfängerarten (Kataloge der Datenbank, einmal je Sitzung geladen) */
export const billingCatalogs = reactive({ statuses: {}, kinds: {}, loaded: false })
let catalogs_pending = null
export function ensureBillingCatalogs() {
    if (billingCatalogs.loaded) return Promise.resolve(billingCatalogs)
    if (!catalogs_pending) {
        catalogs_pending = immoStore().immoBatch([
            { fn: 'entityList', payload: { entity: 'settlement_statuses_immo', limit: 50, columns: ['code', 'name', 'is_locked', 'is_final', 'allows_recalc', 'is_active_version', 'sort'] } },
            { fn: 'entityList', payload: { entity: 'recipient_kinds_immo', limit: 50, columns: ['code', 'name', 'is_landlord_side'] } },
        ]).then(([s, k]) => {
            billingCatalogs.statuses = Object.fromEntries((s.rows || []).map(r => [r.key, { ...r.values, name: r.values.name || r.label }]))
            billingCatalogs.kinds = Object.fromEntries((k.rows || []).map(r => [r.key, { ...r.values, name: r.values.name || r.label }]))
            billingCatalogs.loaded = true
        }).catch(() => { billingCatalogs.loaded = true }).finally(() => { catalogs_pending = null })
    }
    return catalogs_pending
}
