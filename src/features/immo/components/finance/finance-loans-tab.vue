<!-- src/features/immo/components/finance/finance-loans-tab.vue -->
<!-- Darlehensübersicht mit Kennzahlen, Zinsbindungs-Radar und Anlegen eines Darlehens -->
<template>
    <div class="u4-stack">
        <div class="u4-row u4-row--end">
            <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
            <v-btn class="u4-labelled" v-if="store.can('finance.write')" color="primary" variant="flat" size="small" prepend-icon="mdi-plus" @click="create_open = true">{{ t('immo.finance.loan.create') }}</v-btn>
        </div>
        <v-progress-linear v-if="loading && !dash" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="dash">
            <div class="u4-grid">
                <finance-kpi :label="t('immo.finance.loan.total_debt')" :value="formatMoney(dash.total_debt)" :hint="t('immo.finance.loan.count', { n: dash.loans_count })" />
                <finance-kpi :label="t('immo.finance.loan.interest_year')" :value="formatMoney(dash.interest_this_year)" />
                <finance-kpi :label="t('immo.finance.loan.ltv')" :value="dash.ltv_pct === null ? '' : formatPercent(dash.ltv_pct)" :tone="dash.ltv_warning ? 'warn' : ''" :hint="t('immo.finance.loan.ltv_hint', { n: dash.ltv_warn_pct })" />
                <finance-kpi :label="t('immo.finance.loan.radar_count')" :value="dash.fix_radar_count" :tone="dash.fix_radar_count ? 'warn' : 'good'" />
                <finance-kpi :label="t('immo.finance.loan.ank')" :value="(dash.ank_watches?.exceeded || 0) + (dash.ank_watches?.near_limit || 0)" :tone="dash.ank_watches?.exceeded ? 'bad' : dash.ank_watches?.near_limit ? 'warn' : 'good'" :hint="t('immo.finance.loan.ank_hint')" />
            </div>

            <section-card :title="t('immo.finance.loan.radar')" icon="mdi-radar">
                <p class="u4-small u4-muted">{{ t('immo.finance.loan.radar_text') }}</p>
                <p v-if="!radar.length" class="u4-muted">{{ t('immo.finance.loan.radar_empty') }}</p>
                <ul v-else class="u4-card-list">
                    <li v-for="r in radar" :key="r.loan_id">
                        <button type="button" class="u4-card u4-card--click" @click="open(r.loan_id)">
                            <div class="u4-row">
                                <span class="u4-dot" :class="`u4-dot--${radar_color(r)}`" />
                                <span class="u4-card__title u4-grow">{{ r.title }}</span>
                                <span>{{ formatDate(r.fixed_rate_until) }}</span>
                            </div>
                            <span class="u4-small u4-muted">
                                {{ r.expired ? t('immo.finance.loan.expired') : t('immo.finance.loan.days_left', { n: r.days_left }) }} · {{ formatPercent(r.rate_nominal) }} · {{ formatMoney(r.balance) }}
                                <template v-if="r.forward_window_open"> · {{ t('immo.finance.loan.forward_open') }}</template>
                            </span>
                        </button>
                    </li>
                </ul>
            </section-card>

            <section-card :title="t('immo.finance.loan.list')" icon="mdi-bank-outline" plain>
                <div v-if="!loans.length" class="u4-empty">
                    <v-icon size="x-large">mdi-bank-off-outline</v-icon>
                    <p>{{ t('immo.finance.loan.empty') }}</p>
                    <p class="u4-small">{{ t('immo.finance.loan.empty_hint') }}</p>
                </div>
                <div v-else class="u4-table-wrap">
                    <table class="u4-table">
                        <thead>
                            <tr>
                                <th>{{ t('immo.finance.loan.name') }}</th><th>{{ t('immo.finance.loan.type') }}</th><th class="u4-num">{{ t('immo.finance.loan.balance') }}</th><th class="u4-num">{{ t('immo.finance.loan.rate') }}</th>
                                <th>{{ t('immo.finance.loan.fixed_until') }}</th><th class="u4-num">{{ t('immo.finance.loan.instalment') }}</th>
                            </tr>
                        </thead>
                        <tbody>
                            <tr v-for="l in loans" :key="l.loan_id" class="u4-clickable" tabindex="0" @click="open(l.loan_id)" @keydown.enter="open(l.loan_id)">
                                <td>{{ l.title }}</td>
                                <td>{{ catLabel('loan_types_immo', l.loan_type_code) }}</td>
                                <td class="u4-num">{{ formatMoney(l.balance) }}</td>
                                <td class="u4-num">{{ formatPercent(l.rate_nominal) }}</td>
                                <td><span class="u4-dot" :class="`u4-dot--${fix_color(l.fixed_rate_until)}`" />{{ formatDate(l.fixed_rate_until) }}</td>
                                <td class="u4-num">{{ formatMoney(l.instalment_amount) }}</td>
                            </tr>
                        </tbody>
                        <tfoot><tr><th colspan="2">{{ t('immo.finance.loan.sum') }}</th><th class="u4-num">{{ formatMoney(total_balance) }}</th><th colspan="3" /></tr></tfoot>
                    </table>
                </div>
            </section-card>
        </template>

        <loan-create-dialog v-model="create_open" @saved="created" />
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import FinanceKpi from './finance-kpi.vue'
import LoanCreateDialog from './loan-create-dialog.vue'
import { daysUntil } from './finance-util.js'
import './finance.css'

const { t } = useI18n()
const router = useRouter()
const store = immoStore()

const dash = ref(null)
const loans = ref([])
const radar = ref([])
const total_balance = ref(0)
const loading = ref(false)
const error = ref(null)
const create_open = ref(false)

const owner = computed(() => (store.owner_id ? { owner_id: store.owner_id } : {}))

async function load() {
    loading.value = true
    error.value = null
    try {
        const [d, l, r] = await store.immoBatch([
            { fn: 'getImmoFinanceDashboard', payload: { ...owner.value } },
            { fn: 'getImmoLoans', payload: { ...owner.value } },
            { fn: 'getImmoLoanFixRadar', payload: { ...owner.value, months: 60 } },
        ])
        dash.value = d
        loans.value = l.loans || []
        total_balance.value = l.total_balance || 0
        radar.value = r.loans || []
    } catch (e) { error.value = e } finally { loading.value = false }
}
// Ampel nach Katalog der Finanzübersicht: grün über 24 Monate, gelb 24 bis 6 Monate, rot darunter oder abgelaufen
function fix_color(date) {
    const d = daysUntil(date)
    if (d === null) return ''
    return d < 183 ? 'red' : d < 730 ? 'yellow' : 'green'
}
function radar_color(r) { return r.expired ? 'red' : fix_color(r.fixed_rate_until) }
function open(id) { router.push({ name: 'immo-loan', params: { id: String(id) } }) }
function created(id) { load(); if (id) open(id) }

onMounted(load)
</script>
