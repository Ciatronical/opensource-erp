<!-- src/features/immo/views/money/immo.money-profit.vue -->
<!--
    Gewinn-Cockpit (Anforderung A17: "In der Buchhaltung will ich stets über den Gewinn informiert werden").
    Ergebnis je Eigentümer oder Haus, Monat/Jahr/rollierend, Zufluss (Ist) gegen Soll, Vorjahr, Hochrechnung zum Jahresende,
    Wasserfall, Monatsverlauf, Aufstellung nach Kategorien mit Drilldown bis zur Buchung und Herkunft jeder Zahl.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.money.profit.title')" :subtitle="subtitle">
            <template #actions>
                <v-btn variant="text" size="small" prepend-icon="mdi-scale-balance" :disabled="!store.owner_id" @click="compliance_open = true">{{ t('immo.money.legal_check') }}</v-btn>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-refresh" :loading="loading" @click="load">{{ t('immo.refresh') }}</v-btn>
            </template>
        </page-header>
        <money-tabs />

        <money-owner-gate>
            <v-alert v-if="!store.can('ledger.view_profit')" type="warning" variant="tonal">{{ t('immo.money.profit.no_right') }}</v-alert>
            <template v-else>
                <section-card :title="t('immo.money.profit.scope')" icon="mdi-tune-variant" class="immo-money-profit__controls">
                    <v-row density="compact">
                        <v-col cols="12" sm="6" md="3">
                            <v-select v-model="mode" :items="mode_items" :label="t('immo.money.profit.period')" hide-details />
                        </v-col>
                        <v-col v-if="mode === 'year'" cols="12" sm="6" md="2">
                            <v-select v-model="year" :items="years" :label="t('immo.money.profit.year')" hide-details />
                        </v-col>
                        <v-col v-if="mode === 'month'" cols="12" sm="6" md="2">
                            <v-text-field v-model="month" type="month" :label="t('immo.money.profit.month')" hide-details />
                        </v-col>
                        <v-col cols="12" sm="6" md="3">
                            <v-select v-model="building_id" :items="building_items" item-title="label" item-value="key" clearable :label="t('immo.money.profit.house')" :placeholder="t('immo.money.profit.all_houses')" persistent-placeholder hide-details />
                        </v-col>
                        <v-col cols="12" sm="6" md="4">
                            <v-select v-model="basis" :items="basis_items" :label="t('immo.money.profit.basis')" hide-details />
                        </v-col>
                    </v-row>
                    <p class="immo-money-profit__basis-text">{{ t(`immo.money.profit.basis_text.${basis}`) }}</p>
                </section-card>

                <v-progress-linear v-if="loading && !pl" indeterminate class="mt-4" />
                <v-alert v-else-if="error" type="error" variant="tonal" class="mt-4">
                    {{ store.errorText(error) }}
                    <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
                </v-alert>
                <template v-else-if="pl">
                    <div class="immo-money-profit__kpis">
                        <div class="immo-money-kpi immo-money-kpi--main">
                            <div class="immo-money-kpi__label">{{ t(basis === 'accrual' ? 'immo.money.profit.result_accrual' : 'immo.money.profit.result_cash') }}</div>
                            <div class="immo-money-kpi__value">
                                <v-icon v-if="badge" size="small" :color="lightColor(badge.traffic_light)">mdi-circle</v-icon>
                                <money-amount :value="pl.profit" signed />
                            </div>
                            <div class="immo-money-kpi__sub">{{ formatDate(pl.from) }} – {{ formatDate(pl.to) }}</div>
                        </div>
                        <div class="immo-money-kpi">
                            <div class="immo-money-kpi__label">{{ t('immo.money.profit.income') }}</div>
                            <div class="immo-money-kpi__value"><money-amount :value="pl.income" /></div>
                            <div class="immo-money-kpi__sub">{{ t('immo.money.profit.expense') }}: <money-amount :value="pl.expense" /></div>
                        </div>
                        <div v-if="pl.soll" class="immo-money-kpi">
                            <div class="immo-money-kpi__label">{{ t('immo.money.profit.soll_vs_ist') }}</div>
                            <div class="immo-money-kpi__value"><money-amount :value="Number(pl.profit) - Number(pl.soll.profit)" signed /></div>
                            <div class="immo-money-kpi__sub">{{ t('immo.money.profit.soll') }}: <money-amount :value="pl.soll.profit" /></div>
                        </div>
                        <div class="immo-money-kpi">
                            <div class="immo-money-kpi__label">{{ t('immo.money.profit.prev') }}</div>
                            <div class="immo-money-kpi__value"><money-amount :value="pl.prev_profit" /></div>
                            <div class="immo-money-kpi__sub">
                                <template v-if="pl.prev_profit !== null && pl.prev_profit !== undefined">{{ t('immo.money.profit.delta') }}: <money-amount :value="Number(pl.profit) - Number(pl.prev_profit)" signed /></template>
                                <template v-else>{{ t('immo.money.profit.no_prev') }}</template>
                            </div>
                        </div>
                        <div class="immo-money-kpi">
                            <div class="immo-money-kpi__label">{{ t('immo.money.profit.forecast') }}</div>
                            <div class="immo-money-kpi__value"><money-amount :value="pl.forecast?.profit" /></div>
                            <div class="immo-money-kpi__sub">
                                <template v-if="pl.forecast">{{ t('immo.money.profit.forecast_text', { date: formatDate(pl.forecast.as_of), income: formatMoney(pl.forecast.expected_income), expense: formatMoney(pl.forecast.expected_expense) }) }}</template>
                                <template v-else>{{ t('immo.money.profit.no_forecast') }}</template>
                            </div>
                        </div>
                    </div>

                    <v-row class="mt-2">
                        <v-col cols="12" lg="6">
                            <section-card :title="t('immo.money.profit.waterfall')" icon="mdi-chart-waterfall">
                                <money-waterfall :lines="pl.main?.lines || []" :result="Number(pl.profit)" @drill="drill" />
                                <p v-if="!(pl.main?.lines || []).length" class="immo-money-profit__empty">{{ t('immo.money.profit.empty') }}</p>
                            </section-card>
                        </v-col>
                        <v-col cols="12" lg="6">
                            <section-card :title="t('immo.money.profit.trend')" icon="mdi-chart-bar">
                                <money-trend-chart :months="series" />
                                <p class="immo-money-profit__legend"><span class="immo-money-profit__dash" /> {{ t('immo.money.profit.legend_soll') }}</p>
                            </section-card>
                        </v-col>
                    </v-row>

                    <section-card :title="t('immo.money.profit.categories')" icon="mdi-format-list-bulleted" plain class="mt-4">
                        <v-table density="compact" class="immo-money-profit__table">
                            <thead>
                                <tr>
                                    <th>{{ t('immo.money.profit.category') }}</th>
                                    <th class="text-end">{{ t(basis === 'accrual' ? 'immo.money.profit.soll' : 'immo.money.profit.ist') }}</th>
                                    <th v-if="pl.soll" class="text-end">{{ t('immo.money.profit.soll') }}</th>
                                    <th class="text-end">{{ t('immo.money.profit.prev_col') }}</th>
                                    <th class="text-end">{{ t('immo.money.profit.delta') }}</th>
                                </tr>
                            </thead>
                            <tbody v-for="g in groups" :key="g.key">
                                <tr v-if="g.rows.length" class="immo-money-profit__group"><th :colspan="pl.soll ? 5 : 4">{{ t(`immo.money.profit.group.${g.key}`) }}</th></tr>
                                <tr v-for="r in g.rows" :key="r.category_code">
                                    <td>
                                        <button type="button" class="immo-money-profit__cat" @click="drill(r.category_code)">{{ r.name }}</button>
                                        <v-chip v-if="r.pass_through" size="x-small" variant="tonal" class="ml-2">{{ t('immo.money.profit.pass_through') }}</v-chip>
                                        <v-chip v-if="r.category_code === 'depreciation_expense'" size="x-small" variant="tonal" class="ml-2">{{ t('immo.money.profit.no_cash') }}</v-chip>
                                    </td>
                                    <td class="text-end"><money-amount :value="r.amount" /></td>
                                    <td v-if="pl.soll" class="text-end"><money-amount :value="r.soll" /></td>
                                    <td class="text-end"><money-amount :value="r.prev" /></td>
                                    <td class="text-end"><money-amount :value="r.delta" :signed="r.direction !== 'expense'" /></td>
                                </tr>
                                <tr v-if="g.rows.length && g.total !== null" class="immo-money-profit__sum">
                                    <td>{{ t(`immo.money.profit.sum.${g.key}`) }}</td>
                                    <td class="text-end"><money-amount :value="g.total" /></td>
                                    <td v-if="pl.soll" class="text-end"><money-amount :value="g.soll_total" /></td>
                                    <td class="text-end"><money-amount :value="g.prev_total" /></td>
                                    <td class="text-end" />
                                </tr>
                            </tbody>
                            <tfoot>
                                <tr class="immo-money-profit__result">
                                    <th>{{ t('immo.money.profit.result') }}</th>
                                    <th class="text-end"><money-amount :value="pl.profit" signed /></th>
                                    <th v-if="pl.soll" class="text-end"><money-amount :value="pl.soll.profit" signed /></th>
                                    <th class="text-end"><money-amount :value="pl.prev_profit" signed /></th>
                                    <th class="text-end"><money-amount v-if="pl.prev_profit !== null && pl.prev_profit !== undefined" :value="Number(pl.profit) - Number(pl.prev_profit)" signed /></th>
                                </tr>
                            </tfoot>
                        </v-table>
                    </section-card>

                    <section-card v-if="shares.length" :title="t('immo.money.profit.shares')" icon="mdi-home-alert-outline" class="mt-4">
                        <p class="immo-money-profit__hint">{{ t('immo.money.profit.shares_hint') }}</p>
                        <ul class="immo-money-profit__shares">
                            <li v-for="(s, i) in shares" :key="i"><span>{{ s.name }}</span><money-amount :value="s.amount" /></li>
                        </ul>
                    </section-card>

                    <section-card :title="t('immo.money.profit.origin')" icon="mdi-source-branch" class="mt-4">
                        <ul class="immo-money-profit__origin">
                            <li v-for="k in ['rent', 'costs', 'manual', 'loan', 'double']" :key="k">{{ t(`immo.money.profit.origin_${k}`) }}</li>
                        </ul>
                        <p class="immo-money-profit__law">{{ t('immo.money.profit.law') }}</p>
                    </section-card>
                </template>
            </template>
        </money-owner-gate>

        <money-profit-drill v-model="drill_open" :category_code="drill_code" :title="drill_title" :owner_id="store.owner_id" :building_id="building_id" :year="drill_year" />
        <immo-compliance-dialog v-if="store.owner_id" v-model="compliance_open" entity_type="owner" :entity_id="store.owner_id" :title="t('immo.money.legal_check')" />
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import MoneyTabs from '../../components/money/money-tabs.vue'
import MoneyOwnerGate from '../../components/money/money-owner-gate.vue'
import MoneyAmount from '../../components/money/money-amount.vue'
import MoneyWaterfall from '../../components/money/money-waterfall.vue'
import MoneyTrendChart from '../../components/money/money-trend-chart.vue'
import MoneyProfitDrill from '../../components/money/money-profit-drill.vue'
import ImmoComplianceDialog from '../../components/compliance/immo-compliance-dialog.vue'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import { addMonths, lightColor, monthEnd, monthStart, todayIso, yearEnd, yearStart } from '../../composables/useMoney.js'
import { immoStore } from '../../stores/immo.store.js'

const { t } = useI18n()
const store = immoStore()

const mode = ref('year')
const year = ref(new Date().getFullYear())
const month = ref(todayIso().slice(0, 7))
const basis = ref('both')
const building_id = ref(null)
const buildings = ref([])
const pl = ref(null)
const series = ref([])
const badge = ref(null)
const loading = ref(false)
const error = ref(null)
const compliance_open = ref(false)
const drill_open = ref(false)
const drill_code = ref('')
const drill_title = ref('')

const mode_items = computed(() => ['month', 'year', 'rolling'].map(v => ({ value: v, title: t(`immo.money.profit.mode.${v}`) })))
const basis_items = computed(() => ['both', 'cash', 'accrual'].map(v => ({ value: v, title: t(`immo.money.profit.basis_${v}`) })))
const building_items = computed(() => buildings.value)
const years = computed(() => { const y = new Date().getFullYear(); return [y + 1, y, y - 1, y - 2, y - 3, y - 4] })
const subtitle = computed(() => t('immo.money.profit.subtitle'))
const drill_year = computed(() => (mode.value === 'year' ? year.value : Number(String(pl.value?.to || '').slice(0, 4)) || null))

const period = computed(() => {
    if (mode.value === 'year') return { from: yearStart(year.value), to: yearEnd(year.value) }
    if (mode.value === 'month') { const first = `${month.value}-01`; return { from: first, to: monthEnd(first) } }
    const first = monthStart(todayIso())
    return { from: addMonths(first, -11), to: monthEnd(first) }
})
// zwölf Monate für den Verlauf: das Jahr, sonst die zwölf Monate bis zum Ende des Zeitraums
const series_months = computed(() => {
    if (mode.value === 'year') return Array.from({ length: 12 }, (_, i) => `${year.value}-${String(i + 1).padStart(2, '0')}-01`)
    const last = monthStart(period.value.to)
    return Array.from({ length: 12 }, (_, i) => addMonths(last, i - 11))
})

async function load() {
    if (!store.owner_id || !store.can('ledger.view_profit')) return
    loading.value = true
    error.value = null
    const common = { owner_id: store.owner_id, basis: basis.value, building_id: building_id.value || undefined }
    const calls = [
        { fn: 'immo_api_pl', payload: { ...common, ...period.value, compare_prev: true, forecast: true } },
        ...series_months.value.map(m => ({ fn: 'immo_api_pl', payload: { ...common, from: m, to: monthEnd(m), compare_prev: false, forecast: false } })),
    ]
    if (mode.value === 'year') calls.push({ fn: 'immo_api_profit_badge', payload: { owner_id: store.owner_id, year: year.value, building_id: building_id.value || undefined, basis: basis.value === 'both' ? 'cash' : basis.value } })
    try {
        const res = await store.immoBatch(calls)
        pl.value = res[0]
        series.value = series_months.value.map((m, i) => ({ month: m, profit: res[i + 1]?.profit ?? 0, soll: res[i + 1]?.soll?.profit ?? null }))
        badge.value = mode.value === 'year' ? res[res.length - 1] : null
    } catch (e) {
        error.value = e
        pl.value = null
    } finally {
        loading.value = false
    }
}

// Zeilen je Gruppe mit Soll, Vorjahr und Abweichung
const groups = computed(() => {
    if (!pl.value) return []
    const main = pl.value.main?.lines || []
    const soll = Object.fromEntries((pl.value.soll?.lines || []).map(l => [l.category_code, l]))
    const prev = Object.fromEntries((pl.value.prev_year?.lines || []).map(l => [l.category_code, l]))
    const codes = new Set([...main.map(l => l.category_code), ...Object.keys(soll), ...Object.keys(prev)])
    const meta = Object.fromEntries([...(pl.value.prev_year?.lines || []), ...(pl.value.soll?.lines || []), ...main].map(l => [l.category_code, l]))
    const rows = [...codes].map(code => {
        const m = main.find(l => l.category_code === code)
        const base = meta[code]
        const amount = m ? Number(m.amount) : 0
        const p = prev[code] ? Number(prev[code].amount) : null
        return { ...base, amount, soll: soll[code] ? Number(soll[code].amount) : null, prev: p, delta: p === null ? null : (base.direction === 'expense' ? p - amount : amount - p) }
    })
    const mk = (key, filter, total) => {
        const r = rows.filter(filter)
        const sum = (f) => r.reduce((s, x) => s + (Number(f(x)) || 0), 0)
        return { key, rows: r, total: total ? sum(x => x.amount) : null, soll_total: sum(x => x.soll), prev_total: sum(x => x.prev) }
    }
    return [
        mk('income', r => r.in_profit && r.direction === 'income', true),
        mk('expense', r => r.in_profit && r.direction === 'expense', true),
        mk('info', r => !r.in_profit, false),
    ]
})
const shares = computed(() => {
    const s = pl.value?.landlord_shares
    if (!s || !Number(s.total)) return []
    return [...(s.lines || []).map(l => ({ name: l.name, amount: l.amount })), ...(s.non_allocable || []).map(l => ({ name: l.cost_type_code, amount: l.amount }))]
})

function drill(code) {
    if (!code) return
    drill_code.value = code
    const row = (pl.value?.main?.lines || []).find(l => l.category_code === code) || (pl.value?.prev_year?.lines || []).find(l => l.category_code === code)
    drill_title.value = row?.name || code
    drill_open.value = true
}

async function loadBuildings() {
    try {
        buildings.value = (await store.immoCall('entityLookup', { entity: 'buildings_immo', q: '', limit: 100 })).items || []
    } catch { /* ohne Hausauswahl */ }
}
watch([() => store.owner_id, mode, year, month, basis, building_id], load)
onMounted(() => { loadBuildings(); load() })
</script>

<style scoped>
.immo-money-profit__controls { margin-bottom: var(--oserp-gap-lg); }
.immo-money-profit__basis-text { margin: var(--oserp-gap) 0 0; font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-money-profit__kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(190px, 1fr)); gap: var(--oserp-gap); margin-top: var(--oserp-gap-lg); }
.immo-money-kpi { padding: var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); }
.immo-money-kpi--main { background: var(--oserp-primary-faint); border-color: var(--oserp-primary); }
.immo-money-kpi__label { font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-kpi__value { display: flex; align-items: center; gap: var(--oserp-gap-sm); font-size: 1.5rem; font-weight: 600; }
.immo-money-kpi__sub { font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-profit__empty, .immo-money-profit__hint { margin: var(--oserp-gap) 0 0; font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-money-profit__legend { display: flex; align-items: center; gap: var(--oserp-gap-sm); margin: 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-profit__dash { display: inline-block; width: 22px; border-top: 2px dashed var(--oserp-primary); }
.immo-money-profit__cat { all: unset; cursor: pointer; }
.immo-money-profit__cat:hover, .immo-money-profit__cat:focus-visible { text-decoration: underline; }
.immo-money-profit__group th { background: var(--oserp-section-head-bg); font-size: 0.8125rem; }
.immo-money-profit__sum td { font-weight: 600; border-top: 1px solid var(--oserp-border); }
.immo-money-profit__result th { font-size: 1rem; border-top: 2px solid var(--oserp-border); }
.immo-money-profit__shares { margin: 0; padding: 0; list-style: none; }
.immo-money-profit__shares li { display: flex; justify-content: space-between; gap: var(--oserp-gap); }
.immo-money-profit__origin { margin: 0 0 var(--oserp-gap); padding-left: var(--oserp-gap-xl); }
.immo-money-profit__law { margin: 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-profit__table { overflow-x: auto; }
</style>
