<!-- src/features/immo/components/contracts/contract-rent-tab.vue -->
<!--
    Reiter „Miete“: laufende Positionen (Miete, Vorauszahlungen, Zuschläge, Stellplatz …) mit Änderung zum Stichtag,
    Mietverlauf als Zeitstrahl, Staffelplan und Indexklauseln mit Indexständen.
-->
<template>
    <div class="immo-rt">
        <section-card :title="t('immo.contracts.rent.current')" icon="mdi-cash-multiple">
            <p class="immo-rt__hint">{{ t('immo.contracts.rent.current_hint', { date: formatDate(data.as_of) }) }}</p>
            <div v-if="!items.length" class="immo-rt__empty">
                <v-icon size="large">mdi-cash-remove</v-icon>
                <p>{{ t('immo.contracts.rent.none') }}</p>
                <v-btn v-if="can_edit" color="primary" variant="flat" size="large" prepend-icon="mdi-plus" @click="add_open = true">{{ t('immo.contracts.rent.add') }}</v-btn>
            </div>
            <v-table v-else density="comfortable">
                <thead><tr><th>{{ t('immo.contracts.rent.position') }}</th><th class="immo-rt__num">{{ t('immo.contracts.rent.amount') }}</th><th class="immo-rt__num">{{ t('immo.contracts.rent.monthly') }}</th><th>{{ t('immo.contracts.rent.since') }}</th><th>{{ t('immo.contracts.rent.reason') }}</th><th /></tr></thead>
                <tbody>
                    <tr v-for="i in items" :key="i.item_id">
                        <td>{{ i.label || catLabel('contract_item_types_immo', i.item_type_code) }}<span v-if="i.position_no > 1" class="immo-rt__muted"> #{{ i.position_no }}</span></td>
                        <td class="immo-rt__num">{{ formatMoney(i.amount) }}<span v-if="i.interval_code" class="immo-rt__muted"> / {{ catLabel('billing_intervals_immo', i.interval_code) }}</span></td>
                        <td class="immo-rt__num">{{ formatMoney(i.monthly_amount) }}</td>
                        <td>{{ formatDate(i.valid_from) }}</td>
                        <td>{{ i.change_reason_code ? catLabel('change_reasons_immo', i.change_reason_code) : '' }}</td>
                        <td class="immo-rt__act">
                            <v-btn v-if="can_edit" variant="text" color="primary" prepend-icon="mdi-pencil-outline" @click="change(i)">{{ t('immo.contracts.rent.change') }}</v-btn>
                        </td>
                    </tr>
                    <tr class="immo-rt__sum"><td>{{ t('immo.contracts.rent.total') }}</td><td /><td class="immo-rt__num">{{ formatMoney(data.rent.total) }}</td><td colspan="3" /></tr>
                </tbody>
            </v-table>
            <div v-if="(data.rent.upcoming || []).length" class="immo-rt__upcoming">
                <strong>{{ t('immo.contracts.rent.upcoming') }}</strong>
                <ul><li v-for="u in data.rent.upcoming" :key="u.item_id">{{ catLabel('contract_item_types_immo', u.item_type_code) }}: {{ formatMoney(u.amount) }} {{ t('immo.contracts.rent.from', { date: formatDate(u.valid_from) }) }}</li></ul>
            </div>
            <template #actions>
                <v-btn v-if="can_edit" variant="tonal" color="primary" prepend-icon="mdi-plus" @click="add_open = true">{{ t('immo.contracts.rent.add') }}</v-btn>
            </template>
        </section-card>

        <section-card :title="t('immo.contracts.rent.history')" icon="mdi-chart-timeline-variant">
            <p class="immo-rt__hint">{{ t('immo.contracts.rent.history_hint') }}</p>
            <v-progress-linear v-if="hist_loading" indeterminate />
            <div v-else-if="!history.length" class="immo-rt__empty">{{ t('immo.contracts.rent.history_empty') }}</div>
            <template v-else>
                <div class="immo-rt__chips" role="group" :aria-label="t('immo.contracts.rent.history')">
                    <v-chip v-for="k in series_keys" :key="k.key" size="small" :variant="k.key === series ? 'flat' : 'tonal'" :color="k.key === series ? 'primary' : undefined" @click="series = k.key">{{ k.label }}</v-chip>
                </div>
                <svg v-if="chart.points.length > 1" class="immo-rt__chart" :viewBox="`0 0 ${W} ${H}`" role="img" :aria-label="t('immo.contracts.rent.history')">
                    <polyline :points="chart.line" class="immo-rt__line" />
                    <g v-for="(p, i) in chart.points" :key="i">
                        <circle :cx="p.x" :cy="p.y" r="4" class="immo-rt__dot" />
                        <text :x="p.x" :y="p.y - 9" text-anchor="middle" class="immo-rt__tick">{{ formatMoney(p.amount) }}</text>
                    </g>
                </svg>
                <v-timeline side="end" density="compact" class="immo-rt__timeline">
                    <v-timeline-item v-for="h in series_rows" :key="h.item_id" size="x-small" dot-color="primary">
                        <div class="immo-rt__tl-head"><strong>{{ formatMoney(h.amount) }}</strong><span class="immo-rt__muted">{{ formatDate(h.valid_from) }}<template v-if="h.valid_to"> – {{ formatDate(h.valid_to) }}</template></span><v-chip v-if="h.is_planned" size="x-small" variant="tonal">{{ t('immo.contracts.rent.planned') }}</v-chip></div>
                        <div class="immo-rt__muted">{{ h.change_reason }}<template v-if="h.rent_increase_id"> · <router-link :to="{ name: 'immo-rent-increase', params: { id: String(h.rent_increase_id) } }">{{ t('immo.contracts.rent.to_increase') }}</router-link></template></div>
                    </v-timeline-item>
                </v-timeline>
            </template>
        </section-card>

        <section-card :title="t('immo.contracts.rent.steps')" icon="mdi-stairs-up">
            <p class="immo-rt__hint">{{ t('immo.contracts.rent.steps_hint') }}</p>
            <v-table v-if="(data.steps || []).length" density="compact" class="immo-rt__stable">
                <thead><tr><th>{{ t('immo.contracts.rent.step_no') }}</th><th class="immo-rt__num">{{ t('immo.contracts.rent.amount') }}</th><th>{{ t('immo.contracts.rent.since') }}</th><th>{{ t('immo.contracts.rent.step_state') }}</th><th /></tr></thead>
                <tbody>
                    <tr v-for="s in data.steps" :key="s.id">
                        <td>{{ s.step_no }}</td>
                        <td class="immo-rt__num">{{ formatMoney(s.amount) }}</td>
                        <td>{{ formatDate(s.valid_from) }}</td>
                        <td><v-chip size="x-small" variant="tonal" :color="s.valid_from <= data.as_of ? 'success' : undefined">{{ s.valid_from <= data.as_of ? t('immo.contracts.rent.step_effective') : t('immo.contracts.rent.step_planned') }}</v-chip></td>
                        <td class="immo-rt__act"><v-btn v-if="can_edit && s.valid_from > data.as_of" size="small" variant="text" @click="$emit('open-increase', { kind: 'step', lease_step_id: String(s.id) })">{{ t('immo.contracts.rent.step_take') }}</v-btn></td>
                    </tr>
                </tbody>
            </v-table>
            <immo-entity-list :key="`s${bump}`" entity="lease_steps_immo" parent_column="contract_id" :parent_id="contract_id" embedded :navigate="false" @changed="saved" />
        </section-card>

        <section-card :title="t('immo.contracts.rent.index')" icon="mdi-chart-line">
            <p class="immo-rt__hint">{{ t('immo.contracts.rent.index_hint') }}</p>
            <div v-for="k in index_calcs" :key="k.clause.id" class="immo-rt__index">
                <div class="immo-rt__index-head">
                    <strong>{{ catLabel('contract_item_types_immo', k.clause.item_type_code) }}</strong>
                    <span class="immo-rt__muted">{{ t('immo.contracts.rent.index_base', { month: formatDate(k.clause.base_month) }) }}</span>
                </div>
                <v-alert v-if="k.error" type="warning" variant="tonal" density="compact">{{ store.errorText(k.error) }}</v-alert>
                <template v-else-if="k.calc">
                    <dl class="immo-rt__kv">
                        <dt>{{ t('immo.contracts.rent.index_base_value') }}</dt><dd>{{ formatNumber(k.calc.base_value, 3) }}</dd>
                        <dt>{{ t('immo.contracts.rent.index_now') }}</dt><dd>{{ formatNumber(k.calc.new_value, 3) }} ({{ formatDate(k.calc.new_month) }})</dd>
                        <dt>{{ t('immo.contracts.rent.index_change') }}</dt><dd>{{ formatPercent(k.calc.change_pct) }} · {{ formatNumber(k.calc.change_points, 3) }} {{ t('immo.contracts.rent.index_points') }}</dd>
                        <dt>{{ t('immo.contracts.rent.index_new_rent') }}</dt><dd><strong>{{ k.calc.new_rent ? formatMoney(k.calc.new_rent) : '–' }}</strong> <span class="immo-rt__muted">({{ t('immo.contracts.rent.index_old', { amount: formatMoney(k.calc.current_rent) }) }})</span></dd>
                        <dt>{{ t('immo.contracts.rent.index_effective') }}</dt><dd>{{ k.calc.effective_from ? formatDate(k.calc.effective_from) : '–' }}</dd>
                    </dl>
                    <v-alert v-if="!k.calc.threshold_reached" type="info" variant="tonal" density="compact">{{ t('immo.contracts.rent.index_no_threshold') }}</v-alert>
                    <v-alert v-for="(f, fi) in (k.calc.findings || [])" :key="fi" :type="f.severity === 'block' ? 'error' : 'info'" variant="tonal" density="compact" class="immo-rt__find">{{ f.message }}</v-alert>
                    <v-btn v-if="can_edit && k.calc.threshold_reached && k.calc.new_rent" color="primary" variant="flat" prepend-icon="mdi-file-sign" @click="$emit('open-increase', { kind: 'index', clause_id: String(k.clause.id) })">{{ t('immo.contracts.rent.index_prepare') }}</v-btn>
                </template>
            </div>
            <immo-entity-list :key="`i${bump}`" entity="lease_index_clauses_immo" parent_column="contract_id" :parent_id="contract_id" embedded :navigate="false" @changed="saved" />
            <template #actions>
                <v-btn v-if="can_edit" size="small" variant="tonal" prepend-icon="mdi-table-edit" @click="values_open = true">{{ t('immo.contracts.rent.index_values') }}</v-btn>
            </template>
        </section-card>

        <v-dialog v-model="values_open" max-width="560" :fullscreen="display.smAndDown.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.contracts.rent.index_values') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="values_open = false" /></v-card-title>
                <v-card-text>
                    <p class="immo-rt__hint">{{ t('immo.contracts.rent.index_values_hint') }}</p>
                    <v-select v-model="iv.series_code" :items="series_items" :label="t('immo.contracts.rent.index_series')" />
                    <v-text-field v-model="iv.ref_month" type="month" :label="t('immo.contracts.rent.index_month')" />
                    <v-text-field v-model="iv.value" type="number" step="0.001" :label="t('immo.contracts.rent.index_value')" :error-messages="iv_error" />
                    <v-table v-if="recent_values.length" density="compact"><tbody><tr v-for="r in recent_values" :key="r.key"><td>{{ formatDate(r.values.ref_month) }}</td><td class="immo-rt__num">{{ formatNumber(r.values.value, 3) }}</td></tr></tbody></v-table>
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="values_open = false">{{ t('immo.close') }}</v-btn><v-btn color="primary" variant="flat" :loading="iv_busy" :disabled="!iv.series_code || !iv.ref_month || !iv.value" @click="save_index_value">{{ t('immo.save') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>

        <immo-entity-dialog v-model="add_open" entity="contract_items_immo" :title="t('immo.contracts.rent.add_title')" :defaults="{ contract_id, valid_from: data.as_of, position_no: 1, change_reason_code: 'agreement' }" :hide="['contract_id']" :primary="['item_type_code', 'amount', 'valid_from']" @saved="saved" />
        <immo-entity-dialog v-model="change_open" entity="contract_items_immo" :id="change_id" mode="change" :title="t('immo.contracts.rent.change_title', { name: change_name })" :hide="['contract_id', 'item_type_code', 'position_no', 'valid_from']" :primary="['amount', 'change_reason_code']" @saved="saved" />
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney, formatNumber, formatPercent } from '../../composables/useImmoFormat.js'
import ImmoEntityList from '../immo-entity-list.vue'
import ImmoEntityDialog from '../immo-entity-dialog.vue'

const props = defineProps({ data: { type: Object, required: true }, contract_id: { type: Number, required: true }, readonly: Boolean })
const emit = defineEmits(['changed', 'open-increase'])
const { t } = useI18n()
const store = immoStore()
const display = useDisplay()

const W = 600
const H = 150
const bump = ref(0)
const add_open = ref(false)
const change_open = ref(false)
const change_id = ref(null)
const change_name = ref('')
const hist_loading = ref(false)
const history = ref([])
const series = ref('')
const index_calcs = ref([])
const values_open = ref(false)
const iv = ref({ series_code: '', ref_month: '', value: '' })
const iv_error = ref('')
const iv_busy = ref(false)
const recent_values = ref([])

const can_edit = computed(() => !props.readonly && store.can('contract.write'))
const items = computed(() => props.data.rent?.items || [])
const series_items = computed(() => catItems('index_series_immo'))

const series_keys = computed(() => {
    const seen = new Map()
    for (const h of history.value) { const k = `${h.item_type_code}#${h.position_no}`; if (!seen.has(k)) seen.set(k, { key: k, label: catLabel('contract_item_types_immo', h.item_type_code) + (h.position_no > 1 ? ` #${h.position_no}` : '') }) }
    return [...seen.values()]
})
const series_rows = computed(() => history.value.filter(h => `${h.item_type_code}#${h.position_no}` === series.value).sort((a, b) => String(b.valid_from).localeCompare(String(a.valid_from))))
const chart = computed(() => {
    const rows = [...series_rows.value].reverse()
    if (rows.length < 2) return { points: [], line: '' }
    const t0 = new Date(rows[0].valid_from).getTime()
    const t1 = Math.max(new Date(rows[rows.length - 1].valid_from).getTime(), t0 + 86400000)
    const end = Math.max(t1 + (t1 - t0) * 0.12, t1 + 86400000 * 30)
    const amounts = rows.map(r => Number(r.amount))
    const lo = Math.min(...amounts), hi = Math.max(...amounts)
    const x = (d) => 30 + ((new Date(d).getTime() - t0) / (end - t0)) * (W - 60)
    const y = (a) => (hi === lo ? H / 2 : H - 28 - ((a - lo) / (hi - lo)) * (H - 66))
    const points = rows.map(r => ({ x: x(r.valid_from), y: y(Number(r.amount)), amount: r.amount }))
    const coords = []
    points.forEach((p, i) => { if (i) coords.push(`${p.x},${points[i - 1].y}`); coords.push(`${p.x},${p.y}`) })
    coords.push(`${W - 30},${points[points.length - 1].y}`)
    return { points, line: coords.join(' ') }
})

async function load_history() {
    hist_loading.value = true
    try {
        history.value = (await store.immoCall('getRentHistory', { contract_id: props.contract_id, all_types: true })).history || []
        if (!series_keys.value.some(k => k.key === series.value)) series.value = (series_keys.value.find(k => k.key.startsWith('net_cold_rent')) || series_keys.value[0] || {}).key || ''
    } catch { history.value = [] } finally { hist_loading.value = false }
}
async function load_index() {
    const clauses = props.data.index_clauses || []
    const res = await Promise.allSettled(clauses.map(c => store.immoCall('getIndexRent', { clause_id: c.id })))
    index_calcs.value = clauses.map((c, i) => ({ clause: c, calc: res[i].status === 'fulfilled' ? res[i].value : null, error: res[i].status === 'rejected' ? res[i].reason : null }))
    const code = clauses[0]?.series_code
    if (code && !iv.value.series_code) iv.value.series_code = code
}
async function load_recent() {
    if (!iv.value.series_code) { recent_values.value = []; return }
    try { recent_values.value = (await store.immoCall('entityList', { entity: 'index_values_immo', filter: [{ column: 'series_code', op: 'eq', value: iv.value.series_code }], sort: [{ column: 'ref_month', dir: 'desc' }], limit: 6, columns: ['ref_month', 'value'] })).rows || [] } catch { recent_values.value = [] }
}
async function save_index_value() {
    iv_busy.value = true
    iv_error.value = ''
    try {
        await store.immoCall('saveIndexValue', { series_code: iv.value.series_code, ref_month: `${iv.value.ref_month}-01`, value: Number(iv.value.value), source: 'manual' })
        iv.value.value = ''
        await Promise.all([load_recent(), load_index()])
    } catch (e) { iv_error.value = store.errorText(e) } finally { iv_busy.value = false }
}
function change(i) { change_id.value = i.item_id; change_name.value = i.label || catLabel('contract_item_types_immo', i.item_type_code); change_open.value = true }
function saved() { bump.value++; load_history(); emit('changed') }

watch(values_open, (o) => { if (o) load_recent() })
watch(() => iv.value.series_code, load_recent)
watch(() => props.data, () => { load_history(); load_index() })
onMounted(() => { load_history(); load_index() })
</script>

<style scoped>
.immo-rt { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.immo-rt__hint, .immo-rt__muted { color: var(--oserp-text-muted); font-size: 0.875rem; }
.immo-rt__hint { margin-bottom: var(--oserp-gap); }
.immo-rt__num { text-align: right; white-space: nowrap; }
.immo-rt__act { text-align: right; white-space: nowrap; }
.immo-rt__sum { font-weight: 600; }
.immo-rt__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-lg); color: var(--oserp-text-muted); text-align: center; }
.immo-rt__upcoming { margin-top: var(--oserp-gap); }
.immo-rt__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap); }
.immo-rt__chart { width: 100%; max-height: 12rem; background: var(--oserp-surface-soft); border-radius: var(--oserp-radius-sm); }
.immo-rt__line { fill: none; stroke: var(--oserp-primary); stroke-width: 2; }
.immo-rt__dot { fill: var(--oserp-primary); }
.immo-rt__tick { fill: var(--oserp-paper-ink); font-size: 11px; }
.immo-rt__timeline { margin-top: var(--oserp-gap); }
.immo-rt__tl-head { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); align-items: baseline; }
.immo-rt__stable { margin-bottom: var(--oserp-gap); }
.immo-rt__index { padding: var(--oserp-gap); margin-bottom: var(--oserp-gap); border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); }
.immo-rt__index-head { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); align-items: baseline; margin-bottom: var(--oserp-gap-sm); }
.immo-rt__kv { display: grid; grid-template-columns: minmax(8rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0 0 var(--oserp-gap); }
.immo-rt__kv dd { margin: 0; }
.immo-rt__find { margin-bottom: var(--oserp-gap-sm); }
</style>
