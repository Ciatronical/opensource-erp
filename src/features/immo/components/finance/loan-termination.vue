<!-- src/features/immo/components/finance/loan-termination.vue -->
<!--
    Zinsbindungs-Radar je Darlehen: Ende der Zinsbindung, Sonderkündigungsrecht nach § 489 BGB (beide Lesarten mit Daten) und Anschlussvergleich.
    Die Vorfälligkeitsschätzung ist UNVERBINDLICH; maßgeblich ist allein der Bescheid der Bank.
-->
<template>
    <div class="u4-stack">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>

        <section-card :title="t('immo.finance.term.fixation')" icon="mdi-calendar-end">
            <div v-if="early" class="u4-grid">
                <finance-kpi :label="t('immo.finance.loan.fixed_until')" :value="formatDate(early.fixation_end?.date)" :hint="early.fixation_end?.rule" />
                <finance-kpi :label="t('immo.finance.term.notice_months')" :value="early.fixation_end?.notice_months ? t('immo.finance.term.months', { n: early.fixation_end.notice_months }) : ''" />
                <finance-kpi :label="t('immo.finance.term.earliest_effective')" :value="formatDate(early.fixation_end?.earliest_effective)" />
                <finance-kpi :label="t('immo.finance.loan.rate')" :value="formatPercent(early.rate_nominal)" />
            </div>
        </section-card>

        <section-card :title="t('immo.finance.term.s489')" icon="mdi-gavel">
            <p class="u4-note u4-note--legal">{{ t('immo.finance.term.s489_text') }} {{ early?.legal_ref }}</p>
            <v-alert v-if="early && !early.applicable" type="info" variant="tonal" density="compact">{{ t('immo.finance.term.not_applicable') }}</v-alert>
            <div v-if="early?.applicable" class="u4-grid u4-grid--wide">
                <div v-for="r in readings" :key="r.mode" class="u4-card">
                    <span class="u4-card__title">{{ t(`immo.finance.term.mode_${r.mode}`) }}</span>
                    <span class="u4-small u4-muted">{{ t(`immo.finance.term.mode_${r.mode}_hint`) }}</span>
                    <dl class="u4-term__dl">
                        <dt>{{ t('immo.finance.term.ten_year_end') }}</dt><dd>{{ formatDate(r.data.ten_year_end) }}</dd>
                        <dt>{{ t('immo.finance.term.earliest_notice') }}</dt><dd>{{ formatDate(r.data.earliest_notice_on) || '–' }}</dd>
                        <dt>{{ t('immo.finance.term.latest_notice') }}</dt><dd>{{ formatDate(r.data.latest_notice_on) || '–' }}</dd>
                        <dt>{{ t('immo.finance.term.effective_on') }}</dt><dd>{{ formatDate(r.data.effective_on) }}</dd>
                        <dt>{{ t('immo.finance.term.balance_then') }}</dt><dd>{{ formatMoney(r.data.balance_at_effective) }}</dd>
                        <dt>{{ t('immo.finance.term.saving') }}</dt><dd>{{ r.data.savings_year_est === null || r.data.savings_year_est === undefined ? t('immo.finance.term.no_market') : formatMoney(r.data.savings_year_est) }}</dd>
                    </dl>
                    <v-chip size="small" variant="tonal" :color="r.data.notice_possible_today ? 'success' : undefined">{{ t(r.data.notice_possible_today ? 'immo.finance.term.possible' : 'immo.finance.term.not_yet') }}</v-chip>
                </div>
            </div>
            <p v-if="(early?.missing || []).includes('market_rate')" class="u4-small u4-muted">{{ t('immo.finance.term.market_missing') }}</p>
        </section-card>

        <section-card :title="t('immo.finance.term.compare')" icon="mdi-swap-horizontal">
            <div class="u4-note u4-note--warn"><v-icon icon="mdi-alert-circle-outline" size="small" /> <strong>{{ t('immo.finance.term.unbinding') }}</strong> {{ t('immo.finance.term.unbinding_text') }}</div>
            <ul class="u4-card-list">
                <li v-for="(o, i) in offers" :key="i" class="u4-fields u4-term__offer">
                    <v-text-field v-model="o.name" density="compact" :label="t('immo.finance.term.offer_name')" hide-details />
                    <v-text-field v-model="o.rate_pct" type="number" step="0.01" min="0" density="compact" :label="t('immo.finance.loan.rate')" suffix="%" hide-details />
                    <v-text-field v-model="o.fixed_years" type="number" min="1" density="compact" :label="t('immo.finance.fin.fixed')" hide-details />
                    <v-text-field v-model="o.repayment_pct" type="number" step="0.1" min="0" density="compact" :label="t('immo.finance.fin.repayment')" suffix="%" hide-details />
                    <v-text-field v-model="o.fee_amount" type="number" min="0" density="compact" :label="t('immo.finance.fin.fee')" suffix="€" hide-details />
                    <v-btn icon="mdi-close" variant="text" size="small" :aria-label="t('immo.remove')" @click="offers.splice(i, 1)" />
                </li>
            </ul>
            <div class="u4-row">
                <v-btn class="u4-labelled" size="small" variant="text" prepend-icon="mdi-plus" @click="add_offer">{{ t('immo.finance.term.add_offer') }}</v-btn>
                <v-text-field v-model="switch_on" type="date" density="compact" hide-details :label="t('immo.finance.term.switch_on')" class="u4-term__date" />
                <v-spacer />
                <v-btn color="primary" variant="flat" size="small" :disabled="!offers.length" :loading="comparing" @click="compare">{{ t('immo.finance.term.run') }}</v-btn>
            </div>
            <v-alert v-if="compare_error" type="error" variant="tonal" density="compact">{{ store.errorText(compare_error) }}</v-alert>
            <template v-if="cmp">
                <v-alert v-for="w in cmp.warnings || []" :key="w.code" type="warning" variant="tonal" density="compact">{{ w.code === 'NO_MARKET_RATE' ? t('immo.finance.term.no_market_rate') : w.text }}</v-alert>
                <div class="u4-grid">
                    <finance-kpi :label="t('immo.finance.loan.balance')" :value="formatMoney(cmp.balance)" />
                    <finance-kpi :label="t('immo.finance.term.market_rate')" :value="cmp.market_rate_pct === null ? '' : formatPercent(cmp.market_rate_pct)" :hint="cmp.market_rate_date ? formatDate(cmp.market_rate_date) : ''" />
                    <finance-kpi :label="t('immo.finance.term.prepayment')" :value="formatMoney(cmp.prepayment_estimate?.amount)" :hint="t('immo.finance.term.unbinding')" tone="warn" />
                </div>
                <div class="u4-table-wrap">
                    <table class="u4-table">
                        <thead><tr><th>{{ t('immo.finance.term.offer_name') }}</th><th class="u4-num">{{ t('immo.finance.loan.rate') }}</th><th class="u4-num">{{ t('immo.finance.fin.instalment') }}</th><th class="u4-num">{{ t('immo.finance.sched.interest') }}</th><th class="u4-num">{{ t('immo.finance.term.stay_interest') }}</th><th class="u4-num">{{ t('immo.finance.term.saving_before') }}</th><th class="u4-num">{{ t('immo.finance.term.saving_after') }}</th></tr></thead>
                        <tbody>
                            <tr v-for="(o, i) in cmp.offers" :key="i">
                                <td>{{ o.name || `#${i + 1}` }}</td><td class="u4-num">{{ formatPercent(o.rate_pct) }}</td><td class="u4-num">{{ formatMoney(o.instalment_monthly) }}</td>
                                <td class="u4-num">{{ formatMoney(o.interest_over_fixation) }}</td><td class="u4-num">{{ formatMoney(o.stay_interest_same_period) }}</td>
                                <td class="u4-num">{{ formatMoney(o.saving_before_prepayment) }}</td><td class="u4-num">{{ formatMoney(o.saving_after_prepayment_estimate) }}</td>
                            </tr>
                        </tbody>
                    </table>
                </div>
                <p class="u4-small u4-muted">{{ cmp.prepayment_estimate?.note }}</p>
            </template>
        </section-card>

        <section-card :title="t('immo.finance.term.rates')" icon="mdi-chart-timeline-variant">
            <p class="u4-small u4-muted">{{ t('immo.finance.term.rates_text') }}</p>
            <div class="u4-row">
                <v-select v-model="rate.rate_type_code" :items="rate_types" :label="t('immo.finance.term.rate_type')" density="compact" hide-details class="u4-grow" />
                <v-text-field v-model="rate.rate_date" type="date" density="compact" hide-details :label="t('immo.finance.event.date')" />
                <v-text-field v-model="rate.value" type="number" step="0.01" density="compact" hide-details :label="t('immo.finance.loan.rate')" suffix="%" />
                <v-btn size="small" variant="tonal" :disabled="!rate.rate_type_code || !rate.rate_date || !rate.value || !store.can('finance.write')" @click="save_rate">{{ t('immo.save') }}</v-btn>
            </div>
        </section-card>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import { catItems } from '../../composables/useImmoCatalog.js'
import FinanceKpi from './finance-kpi.vue'
import { compact, num, today } from './finance-util.js'
import './finance.css'

const props = defineProps({ loan_id: { type: [Number, String], required: true } })
const { t } = useI18n()
const store = immoStore()

const early = ref(null)
const strict = ref(null)
const loading = ref(false)
const error = ref(null)
const offers = ref([{ name: '', rate_pct: '', fixed_years: 10, repayment_pct: '', fee_amount: '' }])
const switch_on = ref(today())
const cmp = ref(null)
const comparing = ref(false)
const compare_error = ref(null)
const rate = reactive({ rate_type_code: null, rate_date: today(), value: '' })
const rate_types = computed(() => catItems('market_rate_types_immo'))
const readings = computed(() => [early.value && { mode: 'early', data: early.value }, strict.value && { mode: 'strict', data: strict.value }].filter(Boolean))

async function load() {
    loading.value = true
    error.value = null
    try {
        const [a, b] = await store.immoBatch([
            { fn: 'getImmoLoan489', payload: { loan_id: Number(props.loan_id), mode: 'early' } },
            { fn: 'getImmoLoan489', payload: { loan_id: Number(props.loan_id), mode: 'strict' } },
        ])
        early.value = a.termination
        strict.value = b.termination
    } catch (e) { error.value = e } finally { loading.value = false }
}
function add_offer() { offers.value.push({ name: '', rate_pct: '', fixed_years: 10, repayment_pct: '', fee_amount: '' }) }
async function compare() {
    comparing.value = true
    compare_error.value = null
    try {
        cmp.value = await store.immoCall('getImmoLoanRefinanceCompare', {
            loan_id: Number(props.loan_id), switch_on: switch_on.value,
            offers: offers.value.map(o => compact({ name: o.name, rate_pct: num(o.rate_pct), fixed_years: num(o.fixed_years), repayment_pct: num(o.repayment_pct), fee_amount: num(o.fee_amount) })),
        })
    } catch (e) { compare_error.value = e } finally { comparing.value = false }
}
async function save_rate() {
    try {
        await store.immoCall('saveImmoMarketRate', { rate_type_code: rate.rate_type_code, rate_date: rate.rate_date, value: num(rate.value) })
        toast.success(t('immo.finance.term.rate_saved'))
        rate.value = ''
        load()
    } catch (e) { store.showError(e) }
}
onMounted(load)
</script>

<style scoped>
.u4-term__dl { display: grid; grid-template-columns: 1fr auto; gap: var(--oserp-gap-xs) var(--oserp-gap); margin: var(--oserp-gap-sm) 0; font-size: 0.92em; }
.u4-term__dl dt { color: var(--oserp-text-muted); }
.u4-term__dl dd { margin: 0; text-align: right; font-variant-numeric: tabular-nums; }
.u4-term__offer { align-items: center; grid-template-columns: repeat(auto-fit, minmax(7rem, 1fr)) auto; }
.u4-term__date { max-width: 11rem; }
.u4-note--warn { border-left: 3px solid rgb(var(--v-theme-warning)); }
</style>
