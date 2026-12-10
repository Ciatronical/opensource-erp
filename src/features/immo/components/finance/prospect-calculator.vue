<!-- src/features/immo/components/finance/prospect-calculator.vue -->
<!--
    Ankaufsrechner: Eingaben links, zwei Fälle (Basisfall und Vergleichsfall) nebeneinander, Live-Rechnung beim Verstellen.
    Gerechnet wird in der Datenbank (calcImmoProspect); die Oberfläche zeigt nur an. Jede Rechnung ist eine Schätzung auf Grundlage der Eingaben.
-->
<template>
    <div class="u4-stack">
        <div class="u4-note u4-note--legal">{{ t('immo.finance.calc.disclaimer') }}</div>
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>

        <div class="u4-calc">
            <div class="u4-stack u4-calc__in">
                <section-card :title="t('immo.finance.calc.g_buy')" icon="mdi-home-city-outline">
                    <div class="u4-fields">
                        <calc-input v-model="inp.purchase_price" :label="t('immo.finance.calc.in.purchase_price')" suffix="€" :min="0" :max="price_max" :step="5000" :error="field_error.purchase_price" />
                        <v-select v-model="inp.grest_region_code" :items="region_items" :label="t('immo.finance.calc.in.grest_region_code')" clearable :hint="t('immo.finance.calc.grest_hint')" persistent-hint />
                        <calc-input v-model="inp.notary_pct" :label="t('immo.finance.calc.in.notary_pct')" suffix="%" :step="0.1" />
                        <calc-input v-model="inp.register_pct" :label="t('immo.finance.calc.in.register_pct')" suffix="%" :step="0.1" />
                        <calc-input v-model="inp.broker_pct" :label="t('immo.finance.calc.in.broker_pct')" suffix="%" :step="0.01" />
                        <calc-input v-model="inp.other_closing_costs" :label="t('immo.finance.calc.in.other_closing_costs')" suffix="€" :step="100" />
                        <calc-input v-model="inp.renovation_budget" :label="t('immo.finance.calc.in.renovation_budget')" suffix="€" :step="1000" />
                    </div>
                </section-card>
                <section-card :title="t('immo.finance.calc.g_rent')" icon="mdi-cash-multiple">
                    <div class="u4-fields">
                        <calc-input v-model="inp.rent_actual_year" :label="t('immo.finance.calc.in.rent_actual_year')" suffix="€" :step="100" />
                        <calc-input v-model="inp.rent_potential_year" :label="t('immo.finance.calc.in.rent_potential_year')" suffix="€" :step="100" />
                        <v-switch v-model="inp.use_potential" :label="t('immo.finance.calc.in.use_potential')" color="primary" hide-details />
                        <calc-input v-model="inp.vacancy_pct" :label="t('immo.finance.calc.in.vacancy_pct')" suffix="%" :max="25" :step="0.5" />
                    </div>
                </section-card>
                <section-card :title="t('immo.finance.calc.g_run')" icon="mdi-wrench-outline">
                    <div class="u4-fields">
                        <calc-input v-model="inp.area_m2" :label="t('immo.finance.calc.in.area_m2')" suffix="m²" />
                        <calc-input v-model="inp.management_cost_pct" :label="t('immo.finance.calc.in.management_cost_pct')" suffix="%" :step="0.5" />
                        <calc-input v-model="inp.maintenance_per_m2" :label="t('immo.finance.calc.in.maintenance_per_m2')" suffix="€/m²" :step="0.5" />
                        <calc-input v-model="inp.non_allocable_costs" :label="t('immo.finance.calc.in.non_allocable_costs')" suffix="€" :step="100" />
                    </div>
                </section-card>
                <section-card :title="t('immo.finance.calc.g_fin')" icon="mdi-bank-outline">
                    <div class="u4-fields">
                        <calc-input v-model="inp.equity" :label="t('immo.finance.calc.in.equity')" suffix="€" :max="equity_max" :step="5000" />
                        <calc-input v-model="inp.interest_pct" :label="t('immo.finance.calc.in.interest_pct')" suffix="%" :max="9" :step="0.05" />
                        <calc-input v-model="inp.repayment_pct" :label="t('immo.finance.calc.in.repayment_pct')" suffix="%" :max="8" :step="0.1" />
                        <calc-input v-model="inp.fixed_years" :label="t('immo.finance.calc.in.fixed_years')" suffix="J." :max="40" :step="1" />
                    </div>
                </section-card>
                <section-card :title="t('immo.finance.calc.g_tax')" icon="mdi-percent-outline">
                    <div class="u4-fields">
                        <calc-input v-model="inp.marginal_tax_pct" :label="t('immo.finance.calc.in.marginal_tax_pct')" suffix="%" :max="45" :step="0.5" />
                        <calc-input v-model="inp.depreciation_rate_pct" :label="t('immo.finance.calc.in.depreciation_rate_pct')" suffix="%" :step="0.1" />
                        <calc-input v-model="inp.price_land_share_pct" :label="t('immo.finance.calc.in.price_land_share_pct')" suffix="%" :max="80" :step="1" />
                        <calc-input v-model="inp.target_net_yield_pct" :label="t('immo.finance.calc.in.target_net_yield_pct')" suffix="%" :step="0.1" />
                    </div>
                </section-card>
            </div>

            <div class="u4-stack u4-calc__out">
                <section-card :title="t('immo.finance.calc.scenario_b')" icon="mdi-compare-horizontal">
                    <template #actions>
                        <v-btn v-for="p in presets" :key="p.code" size="x-small" variant="tonal" @click="preset(p)">{{ t(`immo.finance.calc.preset.${p.code}`) }}</v-btn>
                        <v-btn size="x-small" variant="text" @click="clear_b">{{ t('immo.finance.calc.clear') }}</v-btn>
                    </template>
                    <p class="u4-small u4-muted">{{ t('immo.finance.calc.scenario_hint') }}</p>
                    <div class="u4-fields">
                        <v-select v-model="b.scenario_code" :items="scenario_items" :label="t('immo.finance.calc.scenario_name')" density="compact" />
                        <v-text-field v-for="f in b_fields" :key="f.key" v-model="b.set[f.key]" type="number" density="compact" :label="t(`immo.finance.calc.in.${f.key}`)" :suffix="f.suffix" :placeholder="base_value(f.key)" />
                    </div>
                </section-card>

                <section-card :title="t('immo.finance.calc.result')" icon="mdi-calculator-variant-outline">
                    <template #actions><v-progress-circular v-if="calculating" indeterminate size="18" width="2" /></template>
                    <div v-if="!cols.length" class="u4-empty"><p>{{ t('immo.finance.calc.no_result') }}</p></div>
                    <div v-else class="u4-table-wrap">
                        <table class="u4-table" :aria-label="t('immo.finance.calc.result')">
                            <thead>
                                <tr><th>{{ t('immo.finance.calc.kpi') }}</th><th v-for="c in cols" :key="c.calc_id" class="u4-num">{{ c.name }}</th></tr>
                            </thead>
                            <tbody>
                                <template v-for="row in rows" :key="row.key">
                                    <tr v-if="row.group"><th :colspan="cols.length + 1" class="u4-calc__group">{{ t(`immo.finance.calc.grp.${row.group}`) }}</th></tr>
                                    <tr v-else>
                                        <td>{{ t(`immo.finance.kpi.${row.key}`) }}<span v-if="row.hint" class="u4-muted u4-small"> {{ t(row.hint) }}</span></td>
                                        <td v-for="c in cols" :key="c.calc_id" class="u4-num" :class="tone(row, c)">{{ show(row, c) }}</td>
                                    </tr>
                                </template>
                            </tbody>
                        </table>
                    </div>
                    <div v-for="c in cols" :key="`w${c.calc_id}`" class="u4-calc__warn">
                        <v-alert v-for="w in c.result.warnings || []" :key="w.code" type="warning" variant="tonal" density="compact">{{ cols.length > 1 ? c.name + ': ' : '' }}{{ warning_text(w) }}</v-alert>
                    </div>
                    <v-alert v-if="missing_fields.length" type="info" variant="tonal" density="compact">
                        {{ t('immo.finance.calc.missing') }} {{ missing_fields.map(f => t(`immo.finance.calc.in.${f}`)).join(', ') }}
                    </v-alert>
                </section-card>
            </div>
        </div>
    </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatMoney, formatNumber, formatPercent } from '../../composables/useImmoFormat.js'
import { catItems } from '../../composables/useImmoCatalog.js'
import CalcInput from './calc-input.vue'
import { compact, debounce, num } from './finance-util.js'
import './finance.css'

const props = defineProps({ prospect: { type: Object, required: true } })
const emit = defineEmits(['calculated'])
const { t, te } = useI18n()
const store = immoStore()

const fields = ['purchase_price', 'grest_region_code', 'notary_pct', 'register_pct', 'broker_pct', 'other_closing_costs', 'renovation_budget', 'rent_actual_year', 'rent_potential_year', 'use_potential',
    'vacancy_pct', 'area_m2', 'management_cost_pct', 'maintenance_per_m2', 'non_allocable_costs', 'equity', 'interest_pct', 'repayment_pct', 'fixed_years', 'marginal_tax_pct',
    'depreciation_rate_pct', 'price_land_share_pct', 'target_net_yield_pct']
const inp = reactive(Object.fromEntries(fields.map(f => [f, f === 'use_potential' ? false : null])))
const b = reactive({ scenario_code: 'pessimistic', set: {} })
const b_fields = [
    { key: 'purchase_price', suffix: '€' }, { key: 'interest_pct', suffix: '%' }, { key: 'repayment_pct', suffix: '%' }, { key: 'vacancy_pct', suffix: '%' },
    { key: 'rent_actual_year', suffix: '€' }, { key: 'equity', suffix: '€' }, { key: 'renovation_budget', suffix: '€' },
]
// Vorschläge zum Ausfüllen des Vergleichsfalls (Abstände zum Basisfall, jederzeit änderbar)
const presets = [
    { code: 'pessimistic', scenario: 'pessimistic', add: { interest_pct: 2 }, set: { vacancy_pct: 10 } },
    { code: 'optimistic', scenario: 'optimistic', add: { interest_pct: -0.5 }, set: { vacancy_pct: 2 } },
]
const results = ref(null)
const calculating = ref(false)
const error = ref(null)
const field_error = reactive({})
const region_items = ref([])
const ready = ref(false)
let seq = 0

const scenario_items = computed(() => catItems('calc_scenarios_immo').filter(s => s.value !== 'base'))
const price_max = computed(() => Math.max(num(inp.purchase_price) || 0, num(props.prospect.asking_price) || 0, 100000) * 1.6)
const equity_max = computed(() => Math.max(num(inp.purchase_price) || 0, 100000) * 1.3)
const cols = computed(() => (results.value?.calcs || []).filter(c => c.result))
const missing_fields = computed(() => [...new Set(cols.value.flatMap(c => c.result.missing || []))].filter(f => te(`immo.finance.calc.in.${f}`)))

const rows = [
    { group: 'invest', key: 'g1' },
    { key: 'closing_total', get: r => r.closing_costs?.total, fmt: 'money', hint: null },
    { key: 'closing_pct', get: r => r.closing_costs?.pct_total, fmt: 'pct' },
    { key: 'investment_total', get: r => r.investment_total, fmt: 'money' },
    { key: 'loan_amount', get: r => r.financing?.loan_amount, fmt: 'money' },
    { key: 'equity', get: r => r.financing?.equity, fmt: 'money' },
    { group: 'income', key: 'g2' },
    { key: 'rent_effective', get: r => r.income?.rent_effective, fmt: 'money' },
    { key: 'noi', get: r => r.income?.noi, fmt: 'money' },
    { key: 'interest_year1', get: r => r.financing?.interest_year1, fmt: 'money' },
    { key: 'principal_year1', get: r => r.financing?.principal_year1, fmt: 'money' },
    { group: 'kpi', key: 'g3' },
    { key: 'gross_yield', get: r => r.kpis?.gross_yield_pct, fmt: 'pct' },
    { key: 'net_yield', get: r => r.kpis?.net_yield_pct, fmt: 'pct' },
    { key: 'factor', get: r => r.kpis?.price_factor, fmt: 'num1' },
    { key: 'cf_before_tax', get: r => r.kpis?.cashflow_before_tax, fmt: 'money', tone: 'cf' },
    { key: 'cf_after_tax', get: r => r.kpis?.cashflow_after_tax, fmt: 'money', tone: 'cf' },
    { key: 'equity_return', get: r => r.kpis?.equity_return_pre_tax_pct, fmt: 'pct' },
    { key: 'equity_return_tax', get: r => r.kpis?.equity_return_after_tax_pct, fmt: 'pct' },
    { key: 'dscr', get: r => r.kpis?.dscr, fmt: 'num2', tone: 'dscr' },
    { key: 'ltv', get: r => r.kpis?.ltv_pct, fmt: 'pct' },
    { key: 'max_price', get: r => r.kpis?.max_price_for_target, fmt: 'money', hint: 'immo.finance.calc.max_price_hint' },
    { key: 'balance_fix', get: r => r.financing?.balance_after_fixation, fmt: 'money' },
]

function show(row, c) {
    const v = row.get(c.result)
    if (v === null || v === undefined) return '–'
    return { money: formatMoney, pct: formatPercent, num1: x => formatNumber(x, 1), num2: x => formatNumber(x, 2) }[row.fmt](v)
}
function tone(row, c) {
    const v = row.get(c.result)
    if (v === null || v === undefined) return ''
    if (row.tone === 'cf') return v < 0 ? 'u4-calc__bad' : ''
    if (row.tone === 'dscr') return v < 1 ? 'u4-calc__bad' : v < 1.2 ? 'u4-calc__warn-cell' : ''
    return ''
}
function warning_text(w) { return te(`immo.finance.calc.warn.${w.code}`) ? t(`immo.finance.calc.warn.${w.code}`) : w.text }
function base_value(key) { const v = inp[key]; return v === null || v === undefined ? '' : String(v) }

function preset(p) {
    b.scenario_code = p.scenario
    const set = {}
    for (const [k, d] of Object.entries(p.add)) { const base = num(inp[k]); if (base !== null) set[k] = Math.round((base + d) * 100) / 100 }
    Object.assign(set, p.set)
    b.set = set
}
function clear_b() { b.set = {} }

function payload() {
    const inputs = compact({ ...inp, use_potential: inp.use_potential || null })
    for (const k of Object.keys(inputs)) if (k !== 'grest_region_code' && k !== 'use_potential') inputs[k] = num(inputs[k])
    // Der Satz kommt aus den Rechtsparametern des Bundeslandes; ein früher gespeicherter Satz würde ihn übersteuern
    const out = { prospect_id: props.prospect.id, inputs: compact(inputs) }
    const set = Object.fromEntries(Object.entries(b.set).filter(([, v]) => num(v) !== null).map(([k, v]) => [k, num(v)]))
    if (Object.keys(set).length) out.scenarios = [{ scenario_code: b.scenario_code || 'custom', name: scenario_items.value.find(s => s.value === b.scenario_code)?.title || b.scenario_code, set }]
    return out
}

async function run() {
    const mine = ++seq
    calculating.value = true
    error.value = null
    Object.keys(field_error).forEach(k => delete field_error[k])
    try {
        const res = await store.immoCall('calcImmoProspect', payload())
        if (mine !== seq) return
        results.value = res
        emit('calculated', res)
    } catch (e) {
        if (mine !== seq) return
        results.value = null
        Object.assign(field_error, store.fieldErrors(e))
        error.value = field_error.purchase_price ? null : e
    } finally {
        if (mine === seq) calculating.value = false
    }
}
const live = debounce(run, 450)
const stop = []

async function init() {
    try {
        const [regions, calcs] = await store.immoBatch([
            { fn: 'entityList', payload: { entity: 'regions_immo', filter: { region_type_code: 'state' }, limit: 50, sort: 'sort' } },
            { fn: 'entityList', payload: { entity: 'prospect_calcs_immo', filter: { prospect_id: props.prospect.id, scenario_code: 'base' }, limit: 5 } },
        ])
        region_items.value = (regions.rows || []).map(r => ({ value: r.key, title: r.label }))
        const last = (calcs.rows || []).map(r => r.key).sort((x, y) => y - x)[0]
        let saved = {}
        if (last) saved = (await store.immoCall('entityGet', { entity: 'prospect_calcs_immo', id: last })).values?.inputs || {}
        const p = props.prospect
        const seed = { purchase_price: p.asking_price, rent_actual_year: p.rent_net_cold_yearly, area_m2: (num(p.living_area_m2) || 0) + (num(p.commercial_area_m2) || 0) || null, broker_pct: p.commission_pct }
        for (const f of fields) {
            const v = saved[f] ?? seed[f] ?? null
            if (f === 'use_potential') inp[f] = !!saved[f]
            else if (f !== 'grest_rate_pct') inp[f] = v
        }
    } catch (e) {
        error.value = e
    }
    ready.value = true
    await run()
}

onMounted(() => {
    init()
    stop.push(watch(inp, () => { if (ready.value) live() }, { deep: true }))
    stop.push(watch(b, () => { if (ready.value) live() }, { deep: true }))
})
onBeforeUnmount(() => { live.cancel(); stop.forEach(s => s()) })
</script>

<style scoped>
.u4-calc { display: grid; gap: var(--oserp-gap); grid-template-columns: minmax(0, 5fr) minmax(0, 7fr); align-items: start; }
.u4-calc__out { position: sticky; top: var(--oserp-gap); }
.u4-calc__bad { color: rgb(var(--v-theme-error)); font-weight: 600; }
.u4-calc__warn-cell { color: rgb(var(--v-theme-warning)); font-weight: 600; }
.u4-calc__group { background: var(--oserp-surface-soft); }
.u4-calc__warn { display: flex; flex-direction: column; gap: var(--oserp-gap-xs); margin-top: var(--oserp-gap-sm); }
@media (max-width: 1100px) {
    .u4-calc { grid-template-columns: minmax(0, 1fr); }
    .u4-calc__out { position: static; order: -1; }
}
</style>
