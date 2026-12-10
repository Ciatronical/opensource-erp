<!-- src/features/immo/components/meters/immo-meter-readings-compact.vue -->
<!--
    Verlaufskurve einer Messstelle für die Übersicht der Akte (nur die Kurve, ohne Tabelle).

    Props: point_id, unit (Kurzzeichen)
-->
<template>
    <div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <immo-reading-chart v-else :points="points" :unit="unit" />
    </div>
</template>

<script setup>
import { ref, watch } from 'vue'
import { immoStore } from '../../stores/immo.store.js'
import ImmoReadingChart from './immo-reading-chart.vue'

const props = defineProps({ point_id: { type: [Number, String], required: true }, unit: { type: String, default: '' } })
const store = immoStore()
const points = ref([])
const loading = ref(false)
const error = ref(null)

async function load() {
    loading.value = true; error.value = null
    try {
        const res = await store.immoCall('entityList', { entity: 'meter_readings_immo', limit: 400, columns: ['reading_date', 'value', 'quality_code', 'is_estimated', 'register_id'],
            sort: [{ column: 'reading_date', dir: 'asc' }], filter: [{ column: 'meter_point_id', op: 'eq', value: Number(props.point_id) }] })
        const rows = (res.rows || []).map(r => ({ id: r.key, ...r.values })).filter(r => r.quality_code !== 'rejected')
        const first_register = rows.find(r => r.register_id)?.register_id
        points.value = rows.filter(r => !first_register || r.register_id === first_register).map(r => ({ id: r.id, date: r.reading_date, value: r.value, estimated: r.is_estimated }))
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => props.point_id, load, { immediate: true })
</script>
