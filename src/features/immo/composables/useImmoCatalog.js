// src/features/immo/composables/useImmoCatalog.js

import { ref } from 'vue'
import { immoStore } from '../stores/immo.store.js'
import { catalogLabel } from './useImmoFormat.js'

/**
 * Kataloge der Datenbank (Tabellen mit code/name), einmal je Tabelle geladen und gemeinsam benutzt.
 * Die Oberfläche übersetzt über immo.catalog.<tabelle>.<code> und fällt auf den Namen der Datenbank zurück.
 */

const cache = ref({})          // tabelle -> { code: { name, active, sort } }
const pending = {}

/** Katalog laden (einmal) */
export function ensureCatalog(table) {
    if (cache.value[table] || pending[table]) return pending[table] || Promise.resolve(cache.value[table])
    const store = immoStore()
    pending[table] = store.immoCall('entityList', { entity: table, limit: 500, include_inactive: true, columns: ['code', 'name', 'active', 'sort'] })
        .then(res => {
            const map = {}
            for (const r of res.rows || []) map[r.key] = { name: r.values.name || r.label, active: r.values.active !== false, sort: r.values.sort ?? 0 }
            cache.value = { ...cache.value, [table]: map }
        })
        .catch(() => { cache.value = { ...cache.value, [table]: {} } })
        .finally(() => { delete pending[table] })
    return pending[table]
}

/** Bezeichnung eines Katalogwerts (Übersetzung, sonst Name der Datenbank, sonst Code); lädt den Katalog bei Bedarf */
export function catLabel(table, code, fallback) {
    ensureCatalog(table)
    return catalogLabel(table, code, cache.value[table]?.[code]?.name ?? fallback ?? String(code ?? ''))
}

/** Auswahlliste [{ value, title }] eines Katalogs (nur aktive, nach Reihenfolge) */
export function catItems(table) {
    ensureCatalog(table)
    const map = cache.value[table] || {}
    return Object.entries(map).filter(([, v]) => v.active).sort((a, b) => a[1].sort - b[1].sort).map(([value, v]) => ({ value, title: catalogLabel(table, value, v.name) }))
}
