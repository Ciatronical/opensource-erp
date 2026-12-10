// src/features/immo/composables/useImmoRefs.js

import { ref } from 'vue'
import { immoStore } from '../stores/immo.store.js'
import { entityLabel, immoEntityRoute } from './useImmoFormat.js'

/**
 * Verweise (Entitätstyp + Nummer) auf Datensätze: Typverzeichnis, Ziel-Route und Klartext
 *
 * Das Verzeichnis entity_types_immo wird einmal geladen und gemeinsam benutzt; die Klartexte
 * mehrerer Verweise werden gebündelt (ein entityLookup je Tabelle) und zwischengespeichert.
 */

const types = ref(null)             // code -> { code, name, table_name }
let types_promise = null
const labels = ref({})              // 'type:id' -> Text
const queue = new Map()             // table -> Set(id)
let timer = null

/** Verzeichnis der Entitätstypen laden (einmal) */
export function loadEntityTypes() {
    if (types.value) return Promise.resolve(types.value)
    if (!types_promise) {
        types_promise = immoStore().immoCall('entityList', { entity: 'entity_types_immo', limit: 500, columns: ['code', 'name', 'table_name'] })
            .then(res => {
                const map = {}
                for (const r of res.rows || []) map[r.values.code] = { code: r.values.code, name: r.values.name, table_name: r.values.table_name }
                types.value = map
                return map
            })
            .catch(e => { types_promise = null; throw e })
    }
    return types_promise
}

/** Tabelle zu einem Entitätstyp (z. B. building -> buildings_immo) */
export function tableOfType(type) {
    return types.value?.[type]?.table_name || null
}

/** Bezeichnung des Typs (übersetzt, sonst Text der Datenbank) */
export function typeLabel(type) {
    const info = types.value?.[type]
    return info ? entityLabel(info.table_name, info.name) : (type || '')
}

/** Route-Objekt zum Datensatz; null, solange das Verzeichnis fehlt */
export function refRoute(type, id) {
    const table = tableOfType(type)
    return table && id ? immoEntityRoute(table, id) : null
}

/** Klartext eines Verweises (gebündelt geladen); liefert den Zwischenspeicher-Schlüssel */
export function refKey(type, id) { return `${type}:${id}` }

export function requestRefLabel(type, id) {
    const table = tableOfType(type)
    if (!table || !id || labels.value[refKey(type, id)]) return
    if (!queue.has(table)) queue.set(table, new Set())
    queue.get(table).add(Number(id))
    if (!timer) timer = setTimeout(flush, 30)
}

async function flush() {
    timer = null
    const jobs = [...queue.entries()]
    queue.clear()
    const store = immoStore()
    const inverse = Object.values(types.value || {})
    await Promise.all(jobs.map(async ([table, ids]) => {
        try {
            const res = await store.immoCall('entityLookup', { entity: table, ids: [...ids], limit: 200 })
            const next = { ...labels.value }
            for (const type of inverse.filter(i => i.table_name === table)) {
                for (const it of res.items || []) next[refKey(type.code, it.key)] = it.label
            }
            labels.value = next
        } catch { /* Verweis zeigt dann nur die Nummer */ }
    }))
}

export function refLabel(type, id) {
    return labels.value[refKey(type, id)] || ''
}
