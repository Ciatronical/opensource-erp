<!-- src/features/immo/components/billing/billing-step-result.vue -->
<!--
    Schritt 4 – Berechnen und Vorschau: Ergebnis je Mieter (Kosten, Vorauszahlung, Nachzahlung oder Guthaben), aufklappbar bis zur einzelnen
    Kostenart mit Schlüssel, Gesamtmenge und Anteil; Leerstandsanteil des Vermieters; Heizkosten (HeizkostenV) und CO2-Aufteilung;
    Vorschau vor dem Rechnen (forecastSettlement); Vergleich mit dem Vorjahr und mit der bisherigen Praxis (compareSettlements, compareSettlementPractice).
    Gerechnet wird ausschließlich in der Datenbank.
-->
<template>
    <div>
        <section-card :title="t('immo.bill.calc.title')" icon="mdi-calculator">
            <template #actions>
                <v-btn color="primary" variant="flat" size="small" prepend-icon="mdi-calculator-variant" class="immo-bill-touch" data-bill="calculate" :loading="work.busy.value === 'calculate'" :disabled="!can_calc" @click="work.calculateAndReview()">
                    {{ work.calculated.value ? t('immo.bill.calc.again') : t('immo.bill.calc.go') }}
                </v-btn>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-eye-outline" class="immo-bill-touch" :loading="forecast_busy" :disabled="!work.store.can('settlement.read')" data-bill="forecast" @click="runForecast">{{ t('immo.bill.calc.forecast') }}</v-btn>
            </template>
            <p class="immo-bill-step__intro">{{ t('immo.bill.calc.intro') }}</p>
            <v-alert v-if="!work.editable.value" type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.bill.locked_hint') }}</v-alert>
            <v-alert v-else-if="!work.precheck.value?.can_calculate" type="warning" variant="tonal" density="compact" class="mb-3">
                {{ t('immo.bill.calc.blocked') }} <a href="#" @click.prevent="work.goStep('check')">{{ t('immo.bill.calc.to_check') }}</a>
            </v-alert>

            <v-alert v-if="!work.calculated.value" type="info" variant="tonal" icon="mdi-calculator-variant-outline" data-bill="not-calculated">{{ t('immo.bill.calc.not_yet') }}</v-alert>
            <template v-else>
                <div class="immo-bill-result__totals">
                    <div v-for="x in totals" :key="x.key" class="immo-bill-result__total"><span class="immo-bill-step__sub">{{ t(`immo.bill.sum.${x.key}`) }}</span><strong>{{ formatMoney(x.value) }}</strong></div>
                </div>

                <div class="immo-bill-step__scroll">
                    <v-table density="comfortable" class="immo-bill-result__table">
                        <thead>
                            <tr>
                                <th>{{ t('immo.bill.tenant') }}</th>
                                <th class="text-end">{{ t('immo.bill.result.costs') }}</th>
                                <th class="text-end">{{ t('immo.bill.result.prepaid') }}</th>
                                <th class="text-end">{{ t('immo.bill.result.balance') }}</th>
                            </tr>
                        </thead>
                        <tbody>
                            <template v-for="r in work.tenants.value" :key="r.id">
                                <tr class="immo-bill-result__row" :data-tenant="r.id" @click="toggle(r.id)">
                                    <td><v-icon size="small">{{ open[r.id] ? 'mdi-chevron-down' : 'mdi-chevron-right' }}</v-icon> <strong>{{ r.recipient_name }}</strong><div class="immo-bill-step__sub">{{ r.unit_label }} · {{ formatDate(r.use_from) }} – {{ formatDate(r.use_to) }}</div></td>
                                    <td class="immo-bill-step__num">{{ formatMoney(r.total_costs) }}</td>
                                    <td class="immo-bill-step__num">{{ formatMoney(r.prepay_used) }}</td>
                                    <td class="immo-bill-step__num">
                                        <v-chip :color="r.balance > 0 ? 'warning' : 'success'" variant="tonal" size="small">{{ r.balance > 0 ? t('immo.bill.result.additional') : t('immo.bill.result.credit') }}</v-chip>
                                        <strong class="immo-bill-result__bal">{{ formatMoney(Math.abs(r.balance)) }}</strong>
                                        <div v-if="r.claim_capped" class="immo-bill-step__sub immo-bill-result__capped">{{ t('immo.bill.result.capped') }}</div>
                                    </td>
                                </tr>
                                <tr v-if="open[r.id]" class="immo-bill-result__detail">
                                    <td colspan="4"><billing-tenant-lines :tenant="r" /></td>
                                </tr>
                            </template>
                            <template v-for="r in work.landlord_rows.value" :key="'l' + r.id">
                                <tr class="immo-bill-result__row immo-bill-result__row--landlord" :data-landlord="r.id" @click="toggle('l' + r.id)">
                                    <td><v-icon size="small">{{ open['l' + r.id] ? 'mdi-chevron-down' : 'mdi-chevron-right' }}</v-icon> <strong>{{ landlordName(r) }}</strong><div class="immo-bill-step__sub">{{ r.unit_label }} · {{ t('immo.bill.result.landlord_hint') }}</div></td>
                                    <td class="immo-bill-step__num">{{ formatMoney(r.total_costs) }}</td>
                                    <td class="immo-bill-step__num">–</td>
                                    <td class="immo-bill-step__num">{{ t('immo.bill.result.landlord_bears') }}</td>
                                </tr>
                                <tr v-if="open['l' + r.id]" class="immo-bill-result__detail"><td colspan="4"><billing-tenant-lines :tenant="r" /></td></tr>
                            </template>
                        </tbody>
                    </v-table>
                </div>

                <div v-if="calc_notes.length" class="mt-4">
                    <h4 class="immo-bill-result__h">{{ t('immo.bill.result.notes') }}</h4>
                    <ul class="immo-bill-list">
                        <li v-for="(n, i) in calc_notes" :key="i" class="immo-bill-list__item">
                            <v-icon :color="SEVERITY_COLOR[n.severity_code]">{{ SEVERITY_ICON[n.severity_code] }}</v-icon>
                            <div class="immo-bill-list__text">{{ n.message }}<div v-if="n.legal_ref" class="immo-bill-step__sub">{{ n.legal_ref }}</div></div>
                        </li>
                    </ul>
                </div>
            </template>
        </section-card>

        <section-card v-if="forecast" :title="t('immo.bill.forecast.title')" icon="mdi-eye-outline" class="mt-4">
            <p class="immo-bill-step__intro">{{ t('immo.bill.forecast.intro', { date: formatDate(forecast.as_of), days: forecast.elapsed_days, total: forecast.period_days }) }}</p>
            <div class="immo-bill-result__totals">
                <div class="immo-bill-result__total"><span class="immo-bill-step__sub">{{ t('immo.bill.forecast.projected') }}</span><strong>{{ formatMoney(forecast.totals?.projected_costs) }}</strong></div>
                <div class="immo-bill-result__total"><span class="immo-bill-step__sub">{{ t('immo.bill.sum.prepayments') }}</span><strong>{{ formatMoney(forecast.totals?.prepayments) }}</strong></div>
                <div class="immo-bill-result__total"><span class="immo-bill-step__sub">{{ t('immo.bill.forecast.expected') }}</span><strong>{{ formatMoney(forecast.totals?.expected_balance) }}</strong></div>
            </div>
            <ul class="immo-bill-list">
                <li v-for="r in forecast.tenants || []" :key="r.settlement_tenant_id" class="immo-bill-list__item">
                    <div class="immo-bill-list__text"><strong>{{ r.recipient_name }}</strong><div class="immo-bill-step__sub">{{ r.unit_label }}</div></div>
                    <span class="immo-bill-step__num">{{ formatMoney(r.projected_costs) }}</span>
                    <v-chip size="small" variant="tonal" :color="r.expected_balance > 0 ? 'warning' : 'success'">{{ r.expected_balance > 0 ? t('immo.bill.result.additional') : t('immo.bill.result.credit') }} {{ formatMoney(Math.abs(r.expected_balance)) }}</v-chip>
                </li>
            </ul>
            <p class="immo-bill-step__sub mt-2">{{ t('immo.bill.forecast.note') }}</p>
        </section-card>

        <section-card v-if="work.calculated.value" :title="t('immo.bill.compare.title')" icon="mdi-compare-horizontal" class="mt-4">
            <template #actions>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-scale-balance" class="immo-bill-touch" :loading="practice_busy" :disabled="!can_calc" data-bill="practice" @click="comparePractice">{{ t('immo.bill.compare.practice') }}</v-btn>
            </template>
            <p class="immo-bill-step__intro">{{ t('immo.bill.compare.intro') }}</p>
            <v-progress-linear v-if="compare_loading" indeterminate />
            <v-alert v-if="compare && !compare.other_settlement_id" type="info" variant="tonal" density="compact">{{ t('immo.bill.compare.none') }}</v-alert>
            <billing-compare-table v-if="compare?.other_settlement_id" :compare="compare" :label="t('immo.bill.compare.prior')" />
            <billing-practice-table v-if="practice" :compare="practice" :label="t('immo.bill.compare.practice_label')" class="mt-4" />
            <v-alert v-if="practice_error" type="error" variant="tonal" density="compact" class="mt-3">{{ practice_error }}</v-alert>
        </section-card>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import BillingTenantLines from './billing-tenant-lines.vue'
import BillingPracticeTable from './billing-practice-table.vue'
import BillingCompareTable from './billing-compare-table.vue'
import { useSettlementWork } from './useSettlementWork.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { SEVERITY_COLOR, SEVERITY_ICON, optional } from './billing.lib.js'
import './billing-step.css'

const { t } = useI18n()
const work = useSettlementWork()
const store = work.store
const can_calc = computed(() => work.editable.value && store.can('settlement.calculate') && !!work.precheck.value?.can_calculate)

const totals = computed(() => {
    const h = work.head.value || {}
    return [
        { key: 'costs', value: h.total_costs }, { key: 'tenant_share', value: h.total_tenant_share }, { key: 'landlord_share', value: h.total_landlord_share },
        { key: 'prepayments', value: h.total_prepayments }, { key: 'balance', value: h.total_balance },
    ].filter(x => x.value !== null && x.value !== undefined)
})
const open = reactive({})
const toggle = (id) => { open[id] = !open[id] }
const landlordName = (r) => r.recipient_name || catLabel('recipient_kinds_immo', r.recipient_kind_code, r.recipient_kind_code)
const calc_notes = computed(() => work.calc_findings.value.filter(f => f.severity_code !== 'info' || f.message))

// Vorschau
const forecast = ref(null)
const forecast_busy = ref(false)
async function runForecast() {
    forecast_busy.value = true
    try {
        const h = work.head.value
        forecast.value = await store.immoCall('forecastSettlement', { billing_group_id: h.billing_group_id, period_from: h.period_from, period_to: h.period_to })
    } catch (e) { store.showError(e) } finally { forecast_busy.value = false }
}

// Vergleich mit dem Vorjahr (Vorfassung) und mit der bisherigen Praxis
const compare = ref(null)
const compare_loading = ref(false)
async function loadCompare() {
    if (!work.calculated.value) return
    compare_loading.value = true
    const r = await optional('compareSettlements', { settlement_id: work.settlement_id.value })
    compare.value = r.data
    compare_loading.value = false
}
const practice = ref(null)
const practice_busy = ref(false)
const practice_error = ref('')
/** Vergleich mit der bisherigen Praxis: rechnet und vergleicht die Datenbank (compareSettlementPractice) */
async function comparePractice() {
    practice_busy.value = true; practice_error.value = ''; practice.value = null
    try {
        practice.value = await store.immoCall('compareSettlementPractice', { settlement_id: work.settlement_id.value })
    } catch (e) {
        practice_error.value = e.code ? store.errorText(e) : e.message
    } finally {
        practice_busy.value = false
    }
}
watch(() => work.head.value?.calculated_at, loadCompare)
onMounted(loadCompare)
</script>

<style scoped>
.immo-bill-result__totals { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.immo-bill-result__total { display: flex; flex-direction: column; padding: var(--oserp-gap-sm) var(--oserp-gap); border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); background: var(--oserp-surface-soft); font-variant-numeric: tabular-nums; }
.immo-bill-result__total strong { font-size: 1.125rem; }
.immo-bill-result__table { min-width: 620px; }
.immo-bill-result__row { cursor: pointer; }
.immo-bill-result__row--landlord { background: var(--oserp-surface-soft); }
.immo-bill-result__bal { margin-left: var(--oserp-gap-sm); }
.immo-bill-result__capped { color: rgb(var(--v-theme-warning)); }
.immo-bill-result__detail > td { padding: 0 !important; background: var(--oserp-surface-soft); }
.immo-bill-result__h { margin: 0 0 var(--oserp-gap-sm); font-size: 1rem; }
</style>
