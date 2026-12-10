<!-- src/features/immo/components/meters/immo-meter-readings.vue -->
<!--
    Ablesungen einer Messstelle: Verlaufskurve und Tabelle (Datum, Register, Stand, Art, Herkunft, Beleg). Neue Ablesung,
    Korrektur über das generische Formular, Foto/Beleg der Ablesung ansehen.

    Props: point { id, name, unit_code }, registers [{ id, label, register_type_code }]
-->
<template>
    <div class="mrd">
        <div class="mrd__bar">
            <v-select v-if="registers.length > 1" v-model="register_id" :items="register_items" :label="t('immo.meters.read.register')" density="compact" hide-details class="mrd__reg" />
            <v-spacer />
            <v-btn v-if="store.can('reading.write') && point.point_kind_code !== 'virtual'" color="primary" variant="flat" size="small" prepend-icon="mdi-plus" @click="read_open = true">{{ t('immo.meters.node.read') }}</v-btn>
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <template v-else>
            <immo-reading-chart :points="chart_points" :unit="unit" />
            <div v-if="!rows.length" class="mrd__empty">
                <p>{{ t('immo.meters.readings.empty') }}</p>
                <p class="mrd__hint">{{ t('immo.meters.readings.empty_hint') }}</p>
            </div>
            <div v-else class="mrd__scroll">
                <table class="mrd__table">
                    <thead>
                        <tr>
                            <th>{{ t('immo.meters.readings.date') }}</th>
                            <th class="mrd__r">{{ t('immo.meters.readings.value') }}</th>
                            <th class="mrd__r">{{ t('immo.meters.readings.delta') }}</th>
                            <th>{{ t('immo.meters.readings.kind') }}</th>
                            <th>{{ t('immo.meters.readings.source') }}</th>
                            <th class="mrd__act" />
                        </tr>
                    </thead>
                    <tbody>
                        <tr v-for="r in rows" :key="r.id" :class="{ 'mrd__row--rejected': r.quality_code === 'rejected' }">
                            <td>{{ formatDate(r.reading_date) }}</td>
                            <td class="mrd__r mrd__num">{{ formatNumber(r.value, 4) }} {{ unitSymbol(r.unit_code || point.unit_code) }}</td>
                            <td class="mrd__r mrd__num" :class="{ 'mrd__neg': delta_of(r) !== null && delta_of(r) < 0 }">{{ delta_of(r) === null ? '–' : (delta_of(r) > 0 ? '+' : '') + formatNumber(delta_of(r), 4) }}</td>
                            <td>{{ catLabel('reading_kinds_immo', r.reading_kind_code, r.reading_kind_code) }}<v-chip v-if="r.is_estimated" size="x-small" variant="tonal" color="warning" class="ml-1">{{ t('immo.meters.node.estimated') }}</v-chip><v-chip v-if="r.quality_code === 'rejected'" size="x-small" variant="tonal" color="error" class="ml-1">{{ t('immo.meters.readings.rejected') }}</v-chip></td>
                            <td>{{ catLabel('reading_sources_immo', r.source_code, r.source_code) }}<span v-if="r.confidence" class="mrd__sub"> · {{ formatPercent(r.confidence * 100) }}</span></td>
                            <td class="mrd__act">
                                <v-btn v-if="r.document_id" icon="mdi-paperclip" size="x-small" variant="text" :aria-label="t('immo.meters.readings.photo')" @click="preview = { id: r.document_id, title: t('immo.meters.readings.photo_title', { date: formatDate(r.reading_date) }) }" />
                                <v-btn v-if="store.can('reading.write')" icon="mdi-pencil-outline" size="x-small" variant="text" :aria-label="t('immo.meters.node.edit')" @click="edit_id = r.id" />
                            </td>
                        </tr>
                    </tbody>
                </table>
            </div>
        </template>
        <immo-reading-dialog v-model="read_open" :point="point" @saved="load" />
        <immo-entity-dialog :model-value="!!edit_id" entity="meter_readings_immo" :id="edit_id ? String(edit_id) : ''" @update:model-value="edit_id = null" @saved="load" />
        <immo-doc-preview-dialog :model-value="!!preview" :doc="preview" @update:model-value="preview = null" />
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatNumber, formatPercent } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoEntityDialog from '../immo-entity-dialog.vue'
import ImmoReadingChart from './immo-reading-chart.vue'
import ImmoReadingDialog from './immo-reading-dialog.vue'
import ImmoDocPreviewDialog from './immo-doc-preview-dialog.vue'
import { unitSymbol } from './useMeters.js'

const props = defineProps({ point: { type: Object, required: true }, registers: { type: Array, default: () => [] } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()

const rows = ref([])
const loading = ref(false)
const error = ref(null)
const register_id = ref(null)
const read_open = ref(false)
const edit_id = ref(null)
const preview = ref(null)

const register_items = computed(() => [{ value: null, title: t('immo.meters.readings.all_registers') }, ...props.registers.map(r => ({ value: r.id, title: r.label || r.register_type_code }))])
const unit = computed(() => unitSymbol(props.registers.find(r => r.id === register_id.value)?.unit_code || props.point.unit_code))
const shown = computed(() => rows.value.filter(r => !register_id.value || r.register_id === register_id.value))
/** Verbrauch seit der vorherigen Ablesung desselben Registers (die Liste ist absteigend nach Datum sortiert) */
const delta_of = (r) => {
    const list = shown.value.filter(x => x.quality_code !== 'rejected' && x.register_id === r.register_id)
    const i = list.findIndex(x => x.id === r.id)
    return i >= 0 && i < list.length - 1 ? Number(r.value) - Number(list[i + 1].value) : null
}
const chart_points = computed(() => shown.value.filter(r => r.quality_code !== 'rejected').map(r => ({ id: r.id, date: r.reading_date, value: r.value, estimated: r.is_estimated })))

async function load() {
    loading.value = true; error.value = null
    try {
        const res = await store.immoCall('entityList', { entity: 'meter_readings_immo', limit: 400, sort: [{ column: 'reading_date', dir: 'desc' }, { column: 'id', dir: 'desc' }],
            columns: ['reading_date', 'register_id', 'value', 'unit_code', 'reading_kind_code', 'source_code', 'quality_code', 'is_estimated', 'document_id', 'confidence'],
            filter: [{ column: 'meter_point_id', op: 'eq', value: Number(props.point.id) }] })
        rows.value = (res.rows || []).map(r => ({ id: r.key, ...r.values }))
        emit('changed')
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => props.point.id, load, { immediate: true })
</script>

<style scoped>
.mrd__bar { display: flex; align-items: center; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.mrd__reg { max-width: 16rem; }
.mrd__empty { text-align: center; color: var(--oserp-text-muted); padding: var(--oserp-gap-lg); }
.mrd__scroll { overflow-x: auto; margin-top: var(--oserp-gap); }
.mrd__table { width: 100%; border-collapse: collapse; min-width: 30rem; }
.mrd__table th { text-align: left; color: var(--oserp-text-muted); font-size: 0.85rem; padding: var(--oserp-gap-sm); border-bottom: 1px solid var(--oserp-border); }
.mrd__table td { padding: var(--oserp-gap-xs) var(--oserp-gap-sm); border-bottom: 1px solid var(--oserp-border-soft); }
.mrd__r { text-align: right !important; }
.mrd__num { font-variant-numeric: tabular-nums; }
.mrd__sub { color: var(--oserp-text-muted); }
.mrd__act { width: 5rem; text-align: right; white-space: nowrap; }
.mrd__neg { color: rgb(var(--v-theme-error)); font-weight: var(--oserp-section-title-weight); }
.mrd__row--rejected { opacity: 0.6; text-decoration: line-through; }
</style>
