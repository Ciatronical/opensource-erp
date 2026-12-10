<!-- src/features/immo/components/meters/immo-reading-batch.vue -->
<!--
    Ablesung erfassen als Tabelle: alle Zähler eines Hauses zum Stichtag auf einen Blick (Vorwert, neuer Wert, Verbrauch sofort,
    Hinweis sofort farbig). Speichern in einem Aufruf (saveReadingsBatch); danach steht je Zeile das Ergebnis der Plausibilität.
    Zwischenablesung bei Mieterwechsel: Ableseweise „Mieterwechsel“, Einheit und Mietvertrag wählen.

    Props: building_id, key_date
    Events: saved
-->
<template>
    <div class="rb">
        <div class="rb__controls">
            <v-text-field v-model="date" type="date" :label="t('immo.meters.batch.key_date')" class="rb__ctl" />
            <v-select v-model="mode" :items="mode_items" :label="t('immo.meters.batch.mode')" class="rb__ctl" />
            <template v-if="mode === 'interim'">
                <v-select v-model="unit_id" :items="unit_items" :label="t('immo.meters.batch.unit')" clearable class="rb__ctl" />
                <v-select v-if="unit_id" v-model="contract_id" :items="contract_items" :label="t('immo.meters.batch.contract')" clearable :no-data-text="t('immo.meters.batch.no_contract')" class="rb__ctl" />
            </template>
        </div>
        <p class="rb__help">{{ t(mode === 'interim' ? 'immo.meters.batch.help_interim' : 'immo.meters.batch.help') }}</p>

        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <div v-else-if="!shown_rows.length" class="rb__empty">
            <v-icon size="x-large">mdi-counter</v-icon>
            <p>{{ t('immo.meters.batch.empty') }}</p>
        </div>
        <template v-else>
            <div class="rb__scroll">
                <table class="rb__table">
                    <thead>
                        <tr>
                            <th>{{ t('immo.meters.batch.col_meter') }}</th>
                            <th class="rb__r">{{ t('immo.meters.batch.col_previous') }}</th>
                            <th class="rb__input">{{ t('immo.meters.batch.col_new') }}</th>
                            <th class="rb__r">{{ t('immo.meters.batch.col_consumption') }}</th>
                            <th>{{ t('immo.meters.batch.col_check') }}</th>
                        </tr>
                    </thead>
                    <tbody>
                        <tr v-for="(r, i) in shown_rows" :key="r.key" :class="`rb__row--${state_of(r)}`">
                            <td>
                                <router-link :to="{ name: 'immo-meter-point', params: { id: String(r.point.id) } }" class="rb__name">{{ r.point.name }}</router-link>
                                <div class="rb__sub">{{ sub_text(r) }}</div>
                            </td>
                            <td class="rb__r">
                                <template v-if="r.previous">{{ formatNumber(r.previous.value, 4) }} {{ r.symbol }}<div class="rb__sub">{{ formatDate(r.previous.date) }}</div></template>
                                <span v-else class="rb__sub">–</span>
                            </td>
                            <td class="rb__input">
                                <v-text-field
                                    v-model="r.input" inputmode="decimal" density="compact" hide-details :suffix="r.symbol" :disabled="!!r.saved_ok || !!r.existing"
                                    :aria-label="t('immo.meters.batch.input_label', { name: r.point.name })" :data-row="i" :error="state_of(r) === 'bad'"
                                    @keydown.enter.prevent="focusRow(i + 1)" @update:model-value="r.result = null"
                                />
                            </td>
                            <td class="rb__r rb__num">{{ consumption_of(r) }}</td>
                            <td class="rb__check">
                                <template v-if="r.existing"><v-icon icon="mdi-check" size="small" /> {{ t('immo.meters.batch.already', { value: formatNumber(r.existing.value, 4) }) }}</template>
                                <template v-else-if="r.result">
                                    <span v-if="!r.result.ok" class="rb__msg rb__msg--error"><v-icon icon="mdi-alert-octagon-outline" size="small" /> {{ error_text(r.result) }}</span>
                                    <template v-else>
                                        <span v-if="!r.result.findings?.length" class="rb__msg"><v-icon icon="mdi-check-circle-outline" color="success" size="small" /> {{ t('immo.meters.batch.saved_ok') }}</span>
                                        <span v-for="f in r.result.findings" :key="f.id" class="rb__msg" :class="`rb__msg--${f.severity_code}`"><v-icon :icon="SEVERITY[f.severity_code]?.icon" :color="SEVERITY[f.severity_code]?.color" size="small" /> {{ f.message }}</span>
                                    </template>
                                </template>
                                <span v-else-if="state_of(r) === 'bad'" class="rb__msg rb__msg--error"><v-icon icon="mdi-alert-octagon-outline" color="error" size="small" /> {{ t('immo.meters.read.falling') }}</span>
                                <span v-else-if="state_of(r) === 'zero'" class="rb__msg rb__msg--warning"><v-icon icon="mdi-alert-outline" color="warning" size="small" /> {{ t('immo.meters.batch.zero') }}</span>
                            </td>
                        </tr>
                    </tbody>
                </table>
            </div>
            <div class="rb__foot">
                <span class="rb__sub">{{ t('immo.meters.batch.filled', { n: filled.length, total: shown_rows.length }) }}</span>
                <v-spacer />
                <v-btn class="meters-labelled" color="primary" variant="flat" prepend-icon="mdi-content-save-outline" :disabled="!filled.length || !store.can('reading.write')" :loading="saving" @click="save">{{ t('immo.meters.batch.save', { n: filled.length }) }}</v-btn>
            </div>
            <v-alert v-if="save_error" type="error" variant="tonal" density="compact" class="mt-2">{{ store.errorText(save_error) }}</v-alert>
        </template>
    </div>
</template>

<script setup>
import { computed, nextTick, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'
import { isoDate, parseNumber, READ_MODES, readMode, SEVERITY, unitSymbol } from './useMeters.js'

const props = defineProps({ building_id: { type: [Number, String], required: true }, key_date: { type: String, default: '' } })
const emit = defineEmits(['saved'])
const { t } = useI18n()
const store = immoStore()

const date = ref(props.key_date || isoDate())
const mode = ref('manual')
const unit_id = ref(null)
const contract_id = ref(null)
const rows = ref([])
const unit_items = ref([])
const contract_items = ref([])
const loading = ref(false)
const saving = ref(false)
const error = ref(null)
const save_error = ref(null)

const mode_items = computed(() => READ_MODES.map(m => ({ value: m.key, title: t(`immo.meters.mode.${m.key}`) })))
const shown_rows = computed(() => rows.value.filter(r => mode.value !== 'interim' || !unit_id.value || r.point.unit_id === unit_id.value))
const filled = computed(() => shown_rows.value.filter(r => !r.saved_ok && !r.existing && parseNumber(r.input) !== null))

const sub_text = (r) => [r.device?.serial_no ? t('immo.meters.node.serial', { no: r.device.serial_no }) : '', r.register_label, r.point.location_text].filter(Boolean).join(' · ')
function diff_of(r) {
    const v = parseNumber(r.input)
    return v === null || !r.previous ? null : v - Number(r.previous.value)
}
const consumption_of = (r) => {
    const d = diff_of(r)
    return d === null ? '' : `${formatNumber(d, 4)} ${r.symbol}`
}
function state_of(r) {
    const d = diff_of(r)
    if (r.result) return r.result.ok ? (r.result.findings?.some(f => f.severity_code === 'blocking') ? 'bad' : r.result.findings?.some(f => f.severity_code === 'warning') ? 'zero' : 'ok') : 'bad'
    if (d === null) return 'idle'
    return d < 0 ? 'bad' : d === 0 ? 'zero' : 'ok'
}
const error_text = (res) => {
    const key = `immo.error.${res.code}`
    return t(key) !== key ? t(key) : (res.detail || res.code)
}

function focusRow(i) {
    nextTick(() => document.querySelector(`.rb [data-row="${i}"]`)?.focus?.() || document.querySelector(`.rb [data-row="${i}"] input`)?.focus())
}

async function load() {
    loading.value = true; error.value = null; save_error.value = null
    try {
        const res = await store.immoCall('getMeterTree', { building_id: Number(props.building_id), on: date.value, to: date.value })
        const points = []
        const walk = (nodes) => { for (const n of nodes || []) { if (n.point.point_kind_code !== 'virtual') points.push(n); walk(n.children) } }
        walk(res.tree)
        const ids = points.map(n => n.point.id)
        const hist = ids.length ? await store.immoCall('entityList', { entity: 'meter_readings_immo', limit: 2000, sort: [{ column: 'reading_date', dir: 'desc' }, { column: 'id', dir: 'desc' }],
            columns: ['meter_point_id', 'register_id', 'reading_date', 'value', 'quality_code', 'reading_kind_code'],
            filter: [{ column: 'meter_point_id', op: 'in', value: ids }, { column: 'reading_date', op: 'lte', value: date.value }] }) : { rows: [] }
        const out = []
        for (const n of points) {
            const regs = n.device?.registers?.length ? n.device.registers : [null]
            for (const reg of regs) {
                const mine = (hist.rows || []).map(r => r.values).filter(v => v.meter_point_id === n.point.id && v.quality_code !== 'rejected' && v.value !== null && (!reg || v.register_id === reg.id || v.register_id === null))
                const existing = mine.find(v => v.reading_date === date.value && v.reading_kind_code !== 'removal_end')
                const prev = mine.find(v => v.reading_date < date.value)
                out.push({
                    key: `${n.point.id}:${reg?.id || 0}`, point: n.point, device: n.device, register_id: reg?.id || null,
                    register_label: regs.length > 1 ? (reg?.label || reg?.register_type_code) : '', symbol: unitSymbol(reg?.unit_code || n.point.unit_code),
                    previous: prev ? { value: prev.value, date: prev.reading_date } : null,
                    existing: existing ? { value: existing.value } : null, input: '', result: null, saved_ok: false,
                })
            }
        }
        rows.value = out
        unit_items.value = [...new Map(out.filter(r => r.point.unit_id).map(r => [r.point.unit_id, r.point.unit_id])).keys()].map(id => ({ value: id, title: '#' + id }))
        await loadUnitNames()
    } catch (e) {
        error.value = e
        rows.value = []
    } finally {
        loading.value = false
    }
}

async function loadUnitNames() {
    const ids = unit_items.value.map(u => u.value)
    if (!ids.length) return
    try {
        const res = await store.immoCall('entityLookup', { entity: 'units_immo', ids, limit: 200 })
        const names = Object.fromEntries((res.items || []).map(i => [i.key, i.label]))
        unit_items.value = unit_items.value.map(u => ({ value: u.value, title: names[u.value] || u.title }))
    } catch { /* Nummern bleiben als Bezeichnung */ }
}

watch(unit_id, async (id) => {
    contract_id.value = null; contract_items.value = []
    if (!id) return
    try {
        const res = await store.immoCall('entityList', { entity: 'contract_objects_immo', limit: 50, filter: [{ column: 'unit_id', op: 'eq', value: id }] })
        contract_items.value = (res.rows || []).map(r => ({ value: r.values.contract_id, title: r.labels?.contract_id || ('#' + r.values.contract_id) }))
    } catch { contract_items.value = [] }
})

async function save() {
    saving.value = true; save_error.value = null
    const m = readMode(mode.value)
    const list = filled.value
    try {
        const res = await store.immoCall('saveReadingsBatch', { readings: list.map(r => ({
            ...(r.register_id ? { register_id: r.register_id } : { meter_point_id: r.point.id }),
            reading_date: date.value, value: parseNumber(r.input), reading_kind_code: m.reading_kind_code, source_code: m.source_code,
            ...(mode.value === 'interim' && contract_id.value ? { contract_id: contract_id.value } : {}),
        })) })
        for (const out of res.results || []) {
            const r = list[out.index - 1]
            if (!r) continue
            r.result = out
            r.saved_ok = !!out.ok
        }
        emit('saved')
    } catch (e) {
        save_error.value = e
    } finally {
        saving.value = false
    }
}

watch(() => props.key_date, v => { if (v) date.value = v })
watch(() => [props.building_id, date.value], load, { immediate: true })
</script>

<style scoped>
.rb__controls { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); }
.rb__ctl { flex: 1 1 14rem; max-width: 22rem; }
.rb__help { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
.rb__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); }
.rb__scroll { overflow-x: auto; }
.rb__table { width: 100%; border-collapse: collapse; min-width: 44rem; }
.rb__table th { text-align: left; font-weight: var(--oserp-section-title-weight); color: var(--oserp-text-muted); padding: var(--oserp-gap-sm); border-bottom: 1px solid var(--oserp-border); font-size: 0.85rem; }
.rb__table td { padding: var(--oserp-gap-sm); border-bottom: 1px solid var(--oserp-border-soft); vertical-align: top; }
.rb__r { text-align: right !important; }
.rb__num { font-variant-numeric: tabular-nums; font-weight: var(--oserp-section-title-weight); }
.rb__input { width: 12rem; }
.rb__name { color: inherit; font-weight: var(--oserp-section-title-weight); text-decoration: none; }
.rb__name:hover { text-decoration: underline; }
.rb__sub { color: var(--oserp-text-muted); font-size: 0.8rem; }
.rb__row--bad td { background: color-mix(in srgb, rgb(var(--v-theme-error)) 8%, transparent); }
.rb__row--zero td { background: color-mix(in srgb, rgb(var(--v-theme-warning)) 8%, transparent); }
.rb__check { font-size: 0.85rem; }
.rb__msg { display: block; }
.rb__foot { display: flex; align-items: center; gap: var(--oserp-gap); padding-top: var(--oserp-gap); }
</style>
