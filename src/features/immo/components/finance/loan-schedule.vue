<!-- src/features/immo/components/finance/loan-schedule.vue -->
<!-- Tilgungsplan als Kurve und Tabelle (Plan und Ist), Restschuld zum Stichtag, CSV-Export -->
<template>
    <div class="u4-stack">
        <div class="u4-row">
            <v-text-field v-model="until" type="date" density="compact" hide-details :label="t('immo.finance.sched.until')" class="u4-sched__date" @update:model-value="load" />
            <v-checkbox v-model="planned" :label="t('immo.finance.sched.planned')" hide-details density="compact" color="primary" @update:model-value="load" />
            <v-spacer />
            <v-btn class="u4-labelled" size="small" variant="tonal" prepend-icon="mdi-download" :disabled="!rows.length" @click="export_csv">{{ t('immo.finance.annex.export') }}</v-btn>
        </div>
        <div class="u4-row">
            <v-text-field v-model="on" type="date" density="compact" hide-details :label="t('immo.finance.sched.balance_on')" class="u4-sched__date" />
            <v-btn size="small" variant="tonal" :disabled="!on" @click="balance">{{ t('immo.finance.sched.show') }}</v-btn>
            <span v-if="bal" class="u4-card__title">{{ formatMoney(bal.balance) }}<span class="u4-small u4-muted"> ({{ t(`immo.finance.sched.basis.${bal.basis}`) }})</span></span>
        </div>
        <v-alert v-for="w in bal?.warnings || []" :key="w.code" type="warning" variant="tonal" density="compact">{{ w.text }}</v-alert>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <div v-if="!rows.length && !loading" class="u4-empty"><p>{{ t('immo.finance.sched.empty') }}</p></div>
        <template v-else-if="rows.length">
            <finance-chart :series="[{ points: rows.map(r => ({ x: r.due_on, y: r.balance_after })) }]" :label="t('immo.finance.sched.chart')" />
            <p class="u4-small u4-muted">{{ t('immo.finance.sched.chart') }}</p>
            <div class="u4-grid" data-test="sched-totals">
                <div class="u4-kpi"><span class="u4-kpi__label">{{ t('immo.finance.sched.total_interest') }}</span><span class="u4-kpi__value" data-test="sched-total-interest">{{ formatMoney(totals.interest) }}</span></div>
                <div class="u4-kpi"><span class="u4-kpi__label">{{ t('immo.finance.sched.total_principal') }}</span><span class="u4-kpi__value" data-test="sched-total-principal">{{ formatMoney(totals.principal) }}</span></div>
                <div v-if="totals.special" class="u4-kpi"><span class="u4-kpi__label">{{ t('immo.finance.sched.total_special') }}</span><span class="u4-kpi__value" data-test="sched-total-special">{{ formatMoney(totals.special) }}</span></div>
                <div class="u4-kpi"><span class="u4-kpi__label">{{ t('immo.finance.sched.total_paid') }}</span><span class="u4-kpi__value">{{ formatMoney(totals.paid) }}</span></div>
            </div>
            <v-btn-toggle v-model="view" mandatory density="comfortable" variant="outlined" divided class="u4-sched__toggle">
                <v-btn value="rows" class="u4-sched__tbtn">{{ t('immo.finance.sched.view_rows') }}</v-btn>
                <v-btn value="years" class="u4-sched__tbtn" data-test="sched-years">{{ t('immo.finance.sched.view_years') }}</v-btn>
            </v-btn-toggle>
            <div v-if="view === 'years'" class="u4-table-wrap">
                <table class="u4-table" data-test="sched-year-table">
                    <thead><tr><th>{{ t('immo.finance.sched.year') }}</th><th class="u4-num">{{ t('immo.finance.sched.interest') }}</th><th class="u4-num">{{ t('immo.finance.sched.principal') }}</th><th class="u4-num">{{ t('immo.finance.sched.special') }}</th><th class="u4-num">{{ t('immo.finance.sched.balance_end') }}</th></tr></thead>
                    <tbody>
                        <tr v-for="y in by_year" :key="y.year"><td>{{ y.year }}</td><td class="u4-num">{{ formatMoney(y.interest) }}</td><td class="u4-num">{{ formatMoney(y.principal) }}</td><td class="u4-num">{{ y.special ? formatMoney(y.special) : '' }}</td><td class="u4-num">{{ formatMoney(y.balance_end) }}</td></tr>
                    </tbody>
                    <tfoot><tr><th>{{ t('immo.finance.sched.sum') }}</th><th class="u4-num">{{ formatMoney(totals.interest) }}</th><th class="u4-num">{{ formatMoney(totals.principal) }}</th><th class="u4-num">{{ totals.special ? formatMoney(totals.special) : '' }}</th><th /></tr></tfoot>
                </table>
            </div>
            <div v-else class="u4-table-wrap u4-sched__table">
                <table class="u4-table">
                    <thead><tr><th>#</th><th>{{ t('immo.finance.ptax.due') }}</th><th class="u4-num">{{ t('immo.finance.loan.instalment') }}</th><th class="u4-num">{{ t('immo.finance.sched.interest') }}</th><th class="u4-num">{{ t('immo.finance.sched.principal') }}</th><th class="u4-num">{{ t('immo.finance.sched.special') }}</th><th class="u4-num">{{ t('immo.finance.loan.balance') }}</th><th>{{ t('immo.finance.dep.state') }}</th></tr></thead>
                    <tbody>
                        <tr v-for="r in rows" :key="r.n">
                            <td>{{ r.n }}</td><td>{{ formatDate(r.due_on) }}</td><td class="u4-num">{{ formatMoney(r.instalment) }}</td><td class="u4-num">{{ formatMoney(r.interest) }}</td>
                            <td class="u4-num">{{ formatMoney(r.principal) }}</td><td class="u4-num">{{ r.special_repay ? formatMoney(r.special_repay) : '' }}</td><td class="u4-num">{{ formatMoney(r.balance_after) }}</td>
                            <td>{{ t(r.is_actual ? 'immo.finance.sched.actual' : 'immo.finance.sched.plan') }}</td>
                        </tr>
                    </tbody>
                </table>
            </div>
        </template>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import FinanceChart from './finance-chart.vue'
import { downloadText, today, toCsv } from './finance-util.js'
import './finance.css'

const props = defineProps({ loan_id: { type: [Number, String], required: true }, fixed_until: { type: String, default: '' } })
const { t } = useI18n()
const store = immoStore()

const rows = ref([])
const until = ref('')
const planned = ref(true)
const on = ref(today())
const bal = ref(null)
const loading = ref(false)
const error = ref(null)
const view = ref('rows')
const r2 = (x) => Math.round(x * 100) / 100
const totals = computed(() => {
    const sum = (k) => r2(rows.value.reduce((n, r) => n + Number(r[k] || 0), 0))
    return { interest: sum('interest'), principal: sum('principal'), special: sum('special_repay'), paid: r2(sum('instalment') + sum('special_repay')) }
})
/** Je Kalenderjahr: Zinsen (für die Steuererklärung), Tilgung, Sondertilgung und Restschuld am Jahresende */
const by_year = computed(() => {
    const m = new Map()
    for (const r of rows.value) {
        const y = String(r.due_on).slice(0, 4)
        const e = m.get(y) || { year: y, interest: 0, principal: 0, special: 0, balance_end: 0 }
        e.interest = r2(e.interest + Number(r.interest || 0)); e.principal = r2(e.principal + Number(r.principal || 0)); e.special = r2(e.special + Number(r.special_repay || 0)); e.balance_end = Number(r.balance_after)
        m.set(y, e)
    }
    return [...m.values()]
})

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('getImmoLoanSchedule', { loan_id: Number(props.loan_id), include_planned: planned.value, ...(until.value ? { until: until.value } : {}) })
        rows.value = res.schedule?.rows || []
    } catch (e) { error.value = e; rows.value = [] } finally { loading.value = false }
}
async function balance() {
    try { bal.value = (await store.immoCall('getImmoLoanBalance', { loan_id: Number(props.loan_id), on: on.value })).balance || null } catch (e) { store.showError(e) }
}
function export_csv() {
    const head = ['#', t('immo.finance.ptax.due'), t('immo.finance.loan.instalment'), t('immo.finance.sched.interest'), t('immo.finance.sched.principal'), t('immo.finance.sched.special'), t('immo.finance.loan.balance')]
    downloadText(`tilgungsplan-${props.loan_id}.csv`, toCsv(head, rows.value.map(r => [r.n, r.due_on, r.instalment, r.interest, r.principal, r.special_repay, r.balance_after].map(v => String(v ?? '').replace('.', ',')))))
}
onMounted(() => { load(); balance() })
</script>

<style scoped>
.u4-sched__date { max-width: 12rem; }
.u4-sched__toggle { align-self: flex-start; }
.u4-sched__tbtn { min-height: 44px; }
.u4-sched__table { max-height: 24rem; overflow-y: auto; }
</style>
