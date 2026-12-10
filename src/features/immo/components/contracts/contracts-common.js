// src/features/immo/components/contracts/contracts-common.js
// Gemeinsame Helfer des Bereichs Verträge: Vertragsarten aus der Datenbank, Kopfzeilen, Fristen-Abstand.

import { ref } from 'vue'
import { immoStore } from '../../stores/immo.store.js'

const contract_types = ref(null)    // code -> { code, name, family_code, direction_code }
let contract_types_pending = null

/** Vertragsarten (Familie und Richtung kommen aus der Datenbank), einmal geladen */
export function loadContractTypes() {
    if (contract_types.value) return Promise.resolve(contract_types.value)
    if (contract_types_pending) return contract_types_pending
    const store = immoStore()
    contract_types_pending = store.immoCall('entityList', { entity: 'contract_types_immo', limit: 100, columns: ['code', 'name', 'family_code', 'direction_code', 'occupies_object'], include_inactive: false })
        .then(res => {
            const map = {}
            for (const r of res.rows || []) map[r.key] = { code: r.key, name: r.values.name || r.label, family_code: r.values.family_code, direction_code: r.values.direction_code, occupies_object: r.values.occupies_object }
            contract_types.value = map
            return map
        })
        .catch(() => { contract_types.value = {}; return {} })
        .finally(() => { contract_types_pending = null })
    return contract_types_pending
}
export { contract_types }

/** Gehört die Vertragsart zu Miete oder Pacht (Familie lease/land_lease)? */
export function isRentalType(code) {
    const f = contract_types.value?.[code]?.family_code
    return f === 'lease' || f === 'land_lease'
}
export const isLandLease = (code) => contract_types.value?.[code]?.family_code === 'land_lease'
export const isIncome = (code) => contract_types.value?.[code]?.direction_code === 'income'
export const isExpense = (code) => contract_types.value?.[code]?.direction_code === 'expense'

/** Codes der Vertragsarten einer Gruppe: 'rental' (Miete/Pacht einnehmend und ausgebend) */
export function typeCodes(filter = () => true) {
    return Object.values(contract_types.value || {}).filter(t => (t.family_code === 'lease' || t.family_code === 'land_lease') && filter(t)).map(t => t.code)
}

/** Tage von heute bis zu einem ISO-Datum (negativ = vorbei) */
export function daysUntil(iso) {
    if (!iso) return null
    const d = new Date(String(iso).slice(0, 10) + 'T00:00:00')
    const t = new Date(); t.setHours(0, 0, 0, 0)
    return Math.round((d - t) / 86400000)
}

export const todayIso = () => {
    const d = new Date()
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

/** Erster Tag des nächsten Monats als ISO-Datum (Vorbelegung für Wirksamkeitstermine) */
export function nextMonthStart(iso) {
    const d = new Date((iso || todayIso()) + 'T00:00:00')
    const n = new Date(d.getFullYear(), d.getMonth() + 1, 1)
    return `${n.getFullYear()}-${String(n.getMonth() + 1).padStart(2, '0')}-01`
}
