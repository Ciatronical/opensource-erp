// src/features/immo/components/meters/useReadingRound.js
// Daten eines Ablese-Rundgangs: Zähler mit Stand, Foto-Vorschläge (auch solche, die nicht am Rundgang hängen, sondern am Haus),
// Zuordnung Vorschlag -> Messstelle über Kontext oder Gerät.

import { computed, ref } from 'vue'
import { immoStore } from '../../stores/immo.store.js'

// Die Liste liefert ohne Spaltenangabe nur die Standardspalten (ohne erkannte Nummer, Gerät, Wert, Sicherheit) – deshalb ausdrücklich anfordern
const PROPOSAL_COLUMNS = ['round_id', 'document_id', 'ai_extraction_id', 'source_code', 'recognized_meter_no', 'recognized_type', 'recognized_manufacturer', 'recognized_calibration_year', 'photo_taken_at',
    'context_meter_point_id', 'context_unit_id', 'context_building_id', 'matched_device_id', 'match_method', 'match_confidence', 'candidates', 'proposal_status_code', 'suggest_new_device', 'suggest_exchange', 'display_error', 'overall_confidence']
const VALUE_COLUMNS = ['proposal_id', 'register_type_code', 'matched_register_id', 'raw_text', 'raw_value', 'raw_unit_code', 'value', 'unit_code', 'key_date', 'reading_kind_code', 'confidence', 'proposal_status_code', 'reading_id', 'finding_count', 'display_order']

export function useReadingRound(round_id) {
    const store = immoStore()
    const round = ref(null)
    const points = ref([])
    const proposals = ref([])
    const findings = ref({})
    const loading = ref(false)
    const error = ref(null)

    /** Zähler mit Zustand: done (Stand in diesem Rundgang), proposal (Foto-Vorschlag offen), open */
    const steps = computed(() => points.value.map(p => ({
        ...p,
        proposals: proposals.value.filter(x => x.meter_point_id === p.meter_point_id),
        state: p.current ? 'done' : proposals.value.some(x => x.meter_point_id === p.meter_point_id && x.values.some(v => ['proposed', 'reviewed'].includes(v.status))) ? 'proposal' : 'open',
    })))
    const open_proposals = computed(() => proposals.value.filter(x => x.values.some(v => ['proposed', 'reviewed'].includes(v.status))))
    const progress = computed(() => ({ done: steps.value.filter(s => s.state === 'done').length, total: steps.value.length }))

    async function load() {
        loading.value = !round.value; error.value = null
        try {
            const res = await store.immoCall('getReadingRound', { round_id: Number(round_id) })
            round.value = res.round
            const base = res.points || []
            const ids = base.map(p => p.meter_point_id)
            // Lage und Einheit je Zähler (für die Reihenfolge und die Anzeige im Handy-Rundgang)
            const [extra, units] = await Promise.all([
                ids.length ? store.immoCall('entityList', { entity: 'meter_points_immo', limit: 500, columns: ['location_text', 'sort'], filter: [{ column: 'id', op: 'in', value: ids }] }).catch(() => ({ rows: [] })) : { rows: [] },
                (() => { const u = [...new Set(base.map(p => p.unit_id).filter(Boolean))]; return u.length ? store.immoCall('entityLookup', { entity: 'units_immo', ids: u, limit: 200 }).catch(() => ({ items: [] })) : { items: [] } })(),
            ])
            const loc = Object.fromEntries((extra.rows || []).map(r => [r.key, r.values.location_text]))
            const unit_names = Object.fromEntries((units.items || []).map(i => [i.key, i.label]))
            points.value = base.map(p => ({ ...p, location_text: loc[p.meter_point_id] || '', unit_name: p.unit_id ? unit_names[p.unit_id] || '' : '' }))
            const building_id = res.round?.building_id
            // Geräte (für die Zuordnung eines Vorschlags über das Gerät) und Vorschläge (am Rundgang oder offen am Haus)
            const [devs, by_round, by_house] = await Promise.all([
                ids.length ? store.immoCall('entityList', { entity: 'meter_devices_immo', limit: 500, columns: ['meter_point_id', 'serial_no'], filter: [{ column: 'meter_point_id', op: 'in', value: ids }] }) : { rows: [] },
                store.immoCall('entityList', { entity: 'reading_proposals_immo', limit: 300, columns: PROPOSAL_COLUMNS, filter: [{ column: 'round_id', op: 'eq', value: Number(round_id) }] }).catch(() => ({ rows: [] })),
                building_id ? store.immoCall('entityList', { entity: 'reading_proposals_immo', limit: 300, columns: PROPOSAL_COLUMNS, filter: [{ column: 'context_building_id', op: 'eq', value: Number(building_id) }, { column: 'proposal_status_code', op: 'eq', value: 'proposed' }] }).catch(() => ({ rows: [] })) : { rows: [] },
            ])
            const device_point = Object.fromEntries((devs.rows || []).map(r => [r.key, r.values.meter_point_id]))
            const map = new Map()
            for (const r of [...(by_round.rows || []), ...(by_house.rows || [])]) map.set(r.key, { id: r.key, ...r.values })
            const list = [...map.values()]
            const pids = list.map(x => x.id)
            const vals = pids.length ? await store.immoCall('entityList', { entity: 'reading_proposal_values_immo', limit: 1000, columns: VALUE_COLUMNS, sort: [{ column: 'display_order', dir: 'asc' }], filter: [{ column: 'proposal_id', op: 'in', value: pids }] }) : { rows: [] }
            const by_proposal = {}
            for (const r of vals.rows || []) (by_proposal[r.values.proposal_id] ||= []).push({ id: r.key, ...r.values, status: r.values.proposal_status_code })
            proposals.value = list.map(x => ({
                ...x, status: x.proposal_status_code, values: by_proposal[x.id] || [],
                meter_point_id: x.context_meter_point_id || device_point[x.matched_device_id] || null,
            })).sort((a, b) => a.id - b.id)
            if (ids.length) {
                const open = await store.immoCall('entityList', { entity: 'compliance_findings_immo', limit: 300, columns: ['meter_point_id', 'severity_code', 'message'],
                    filter: [{ column: 'meter_point_id', op: 'in', value: ids }, { column: 'status_code', op: 'eq', value: 'open' }] }).catch(() => ({ rows: [] }))
                const f = {}
                for (const r of open.rows || []) (f[r.values.meter_point_id] ||= []).push(r.values)
                findings.value = f
            }
        } catch (e) {
            error.value = e
        } finally {
            loading.value = false
        }
    }

    return { round, points, steps, proposals, open_proposals, findings, progress, loading, error, load }
}
