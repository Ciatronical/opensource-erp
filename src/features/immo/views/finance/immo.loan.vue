<!-- src/features/immo/views/finance/immo.loan.vue -->
<!-- Darlehensakte: Konditionen (Phasen), Auszahlungen, Tilgungsplan, Ereignisse, Zinsbindungs-Radar mit § 489 BGB, Sicherheiten, Objekte, Dokumente -->
<template>
    <div class="u4-stack">
        <page-header :title="title" :subtitle="subtitle" :back-to="{ name: 'immo-finance', query: { tab: 'loans' } }">
            <template #actions>
                <v-btn class="u4-labelled" v-if="loan && store.can('finance.write')" variant="tonal" size="small" prepend-icon="mdi-pencil" @click="edit_open = true">{{ t('immo.edit') }}</v-btn>
            </template>
        </page-header>
        <v-progress-linear v-if="loading && !data" indeterminate />
        <v-alert v-else-if="missing" type="info" variant="tonal">{{ t('immo.finance.not_available') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="data">
            <div class="u4-grid">
                <finance-kpi :label="t('immo.finance.loan.balance')" :value="formatMoney(data.balance?.balance)" :hint="t(`immo.finance.sched.basis.${data.balance?.basis}`)" />
                <finance-kpi :label="t('immo.finance.loan.rate')" :value="formatPercent(data.status?.term?.rate_nominal)" />
                <finance-kpi :label="t('immo.finance.loan.fixed_until')" :value="formatDate(data.status?.term?.fixed_rate_until)" :hint="months_hint" :tone="data.status?.fixation_expired ? 'bad' : (data.status?.fixation_months_left ?? 99) < 12 ? 'warn' : ''" />
                <finance-kpi :label="t('immo.finance.loan.nominal')" :value="formatMoney(loan.nominal_amount)" />
                <finance-kpi :label="t('immo.finance.loan.instalment')" :value="formatMoney(data.status?.term?.instalment_amount ?? first_instalment)" :hint="!data.status?.term?.instalment_amount && first_instalment ? t('immo.finance.loan.instalment_calculated') : ''" />
            </div>
            <v-alert v-for="w in data.status?.warnings || []" :key="w.code" type="warning" variant="tonal" density="compact">{{ w.text }}</v-alert>

            <v-tabs v-model="tab" show-arrows density="comfortable" class="u4-tabs">
                <v-tab class="u4-labelled" v-for="x in tabs" :key="x.key" :value="x.key" :prepend-icon="x.icon">{{ t(`immo.finance.loan.tab.${x.key}`) }}</v-tab>
            </v-tabs>

            <div v-if="tab === 'terms'" class="u4-stack">
                <section-card :title="t('immo.finance.loan.terms')" icon="mdi-timeline-text-outline" plain>
                    <template #actions><v-btn class="u4-labelled" v-if="store.can('finance.write')" size="small" variant="tonal" prepend-icon="mdi-plus" @click="open_term">{{ t('immo.finance.loan.new_term') }}</v-btn></template>
                    <div class="u4-table-wrap">
                        <table class="u4-table">
                            <thead><tr><th>{{ t('immo.finance.loan.phase') }}</th><th>{{ t('immo.finance.loan.term_from') }}</th><th class="u4-num">{{ t('immo.finance.loan.rate') }}</th><th class="u4-num">{{ t('immo.finance.fin.repayment') }}</th><th>{{ t('immo.finance.loan.fixed_until') }}</th><th>{{ t('immo.finance.loan.repayment_type') }}</th></tr></thead>
                            <tbody>
                                <tr v-for="x in data.terms" :key="x.id" :class="{ 'u4-muted': x.valid_to }">
                                    <td>{{ x.phase_no }}</td><td>{{ formatDate(x.valid_from) }}<template v-if="x.valid_to"> – {{ formatDate(x.valid_to) }}</template></td>
                                    <td class="u4-num">{{ formatPercent(x.rate_nominal) }}</td><td class="u4-num">{{ formatPercent(x.initial_repayment_pct) }}</td><td>{{ formatDate(x.fixed_rate_until) }}</td>
                                    <td>{{ catLabel('repayment_types_immo', x.repayment_type_code) }}</td>
                                </tr>
                            </tbody>
                        </table>
                    </div>
                </section-card>
                <section-card :title="t('immo.finance.loan.disbursements')" icon="mdi-cash-fast" plain>
                    <p v-if="!data.disbursements.length" class="u4-muted u4-small">{{ t('immo.finance.loan.no_disb') }}</p>
                    <div v-else class="u4-table-wrap">
                        <table class="u4-table">
                            <thead><tr><th>{{ t('immo.finance.event.date') }}</th><th class="u4-num">{{ t('immo.finance.dep.amount') }}</th></tr></thead>
                            <tbody><tr v-for="d in data.disbursements" :key="d.id"><td>{{ formatDate(d.disbursed_on) }}<span v-if="d.is_planned" class="u4-muted u4-small"> ({{ t('immo.finance.event.planned') }})</span></td><td class="u4-num">{{ formatMoney(d.amount) }}</td></tr></tbody>
                        </table>
                    </div>
                </section-card>
            </div>
            <loan-schedule v-else-if="tab === 'schedule'" :loan_id="id" />
            <loan-events v-else-if="tab === 'events'" :loan_id="id" :events="data.events" @changed="load" />
            <loan-termination v-else-if="tab === 'radar'" :loan_id="id" />
            <div v-else-if="tab === 'collateral'" class="u4-stack">
                <immo-entity-list entity="loan_collaterals_immo" parent_column="loan_id" :parent_id="id" embedded :defaults="{ loan_id: Number(id) }" :title="t('immo.finance.loan.tab.collateral')" />
                <p class="u4-note">{{ t('immo.finance.loan.collateral_hint') }}</p>
            </div>
            <div v-else-if="tab === 'shares'" class="u4-stack">
                <immo-entity-list entity="loan_object_shares_immo" parent_column="loan_id" :parent_id="id" embedded :defaults="{ loan_id: Number(id) }" :title="t('immo.finance.loan.tab.shares')" />
                <p class="u4-note u4-note--legal">{{ t('immo.finance.loan.shares_hint') }}</p>
            </div>
            <section-card v-else :title="t('immo.finance.loan.tab.documents')" icon="mdi-paperclip">
                <immo-attachment-tab kind="documents" entity_type="loan" :entity_id="id" />
            </section-card>
        </template>

        <v-dialog v-model="term_open" max-width="560" :fullscreen="display.xs.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.loan.new_term') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="term_open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <p class="u4-small u4-muted">{{ t('immo.finance.loan.new_term_hint') }}</p>
                    <div class="u4-fields">
                        <v-text-field v-model="term.valid_from" type="date" :label="t('immo.finance.loan.term_from')" />
                        <v-text-field v-model="term.rate_nominal" type="number" step="0.01" min="0" :label="t('immo.finance.loan.rate')" suffix="%" />
                        <v-text-field v-model="term.initial_repayment_pct" type="number" step="0.1" min="0" :label="t('immo.finance.fin.repayment')" suffix="%" />
                        <v-text-field v-model="term.fixed_rate_until" type="date" :label="t('immo.finance.loan.fixed_until')" />
                        <v-text-field v-model="term.instalment_amount" type="number" min="0" :label="t('immo.finance.loan.instalment')" suffix="€" />
                    </div>
                    <v-alert v-if="term_error" type="error" variant="tonal" density="compact">{{ store.errorText(term_error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="term_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!term.valid_from || !term.rate_nominal" @click="save_term">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
        <immo-entity-dialog v-model="edit_open" entity="loans_immo" :id="id" :title="t('immo.edit')" @saved="load" />
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoEntityList from '../../components/immo-entity-list.vue'
import ImmoEntityDialog from '../../components/immo-entity-dialog.vue'
import ImmoAttachmentTab from '../../components/immo-attachment-tab.vue'
import FinanceKpi from '../../components/finance/finance-kpi.vue'
import LoanSchedule from '../../components/finance/loan-schedule.vue'
import LoanEvents from '../../components/finance/loan-events.vue'
import LoanTermination from '../../components/finance/loan-termination.vue'
import { compact, num } from '../../components/finance/finance-util.js'
import '../../components/finance/finance.css'

const props = defineProps({ id: { type: [String, Number], default: null } })
const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const display = useDisplay()
const store = immoStore()

const id = computed(() => props.id ?? route.params.id)
const data = ref(null)
const contract_title = ref('')
const loading = ref(false)
const missing = ref(false)
const error = ref(null)
const edit_open = ref(false)
const term_open = ref(false)
const term_error = ref(null)
const term = reactive({ valid_from: '', rate_nominal: '', initial_repayment_pct: '', fixed_rate_until: '', instalment_amount: '' })
const tabs = [
    { key: 'terms', icon: 'mdi-timeline-text-outline' }, { key: 'schedule', icon: 'mdi-chart-areaspline' }, { key: 'events', icon: 'mdi-calendar-check-outline' }, { key: 'radar', icon: 'mdi-radar' },
    { key: 'collateral', icon: 'mdi-shield-home-outline' }, { key: 'shares', icon: 'mdi-home-city-outline' }, { key: 'documents', icon: 'mdi-paperclip' },
]
const tab = ref(tabs.some(x => x.key === route.query.tab) ? route.query.tab : 'terms')
const loan = computed(() => data.value?.loan || {})
const title = computed(() => contract_title.value || t('immo.finance.loan.title'))
const subtitle = computed(() => (loan.value.loan_type_code ? catLabel('loan_types_immo', loan.value.loan_type_code) : ''))
const first_instalment = ref(null)
const months_hint = computed(() => {
    const s = data.value?.status
    if (!s) return ''
    // weniger als ein Monat bis zum Ende der Zinsbindung: Tage nennen („noch 0 Mon.“ wäre irreführend)
    if (!s.fixation_expired && s.fixation_months_left === 0 && s.term?.fixed_rate_until) {
        const days = Math.ceil((new Date(s.term.fixed_rate_until + 'T00:00:00') - new Date(new Date().toDateString())) / 86400000)
        if (days >= 0) return t('immo.finance.loan.days_left', { n: days })
    }
    return s.fixation_expired ? t('immo.finance.loan.expired') : s.fixation_months_left !== null && s.fixation_months_left !== undefined ? t('immo.finance.term.months_left', { n: s.fixation_months_left }) : ''
})

async function load() {
    loading.value = true
    error.value = null
    missing.value = false
    try {
        const [res, c] = await store.immoBatch([{ fn: 'getImmoLoan', payload: { loan_id: Number(id.value) } }, { fn: 'entityGet', payload: { entity: 'contracts_immo', id: Number(id.value) } }])
        data.value = res
        contract_title.value = c.label || ''
        // Rate: ohne vereinbarte Rate steht sie im Tilgungsplan (erste Zeile, nur zwei Monate abfragen)
        first_instalment.value = null
        if (res.status?.term && !res.status.term.instalment_amount && res.loan?.first_instalment_on) {
            const d = new Date(res.loan.first_instalment_on + 'T00:00:00'); d.setMonth(d.getMonth() + 2)
            try { first_instalment.value = (await store.immoCall('getImmoLoanSchedule', { loan_id: Number(id.value), include_planned: true, until: d.toISOString().slice(0, 10) })).schedule?.rows?.[0]?.instalment ?? null } catch { /* Rate bleibt leer */ }
        }
    } catch (e) {
        if (e.isMissing || e.code === 'IMMO_NOT_FOUND') missing.value = true
        else error.value = e
    } finally { loading.value = false }
}
function open_term() { Object.assign(term, { valid_from: '', rate_nominal: '', initial_repayment_pct: data.value?.status?.term?.initial_repayment_pct ?? '', fixed_rate_until: '', instalment_amount: '' }); term_error.value = null; term_open.value = true }
async function save_term() {
    term_error.value = null
    const cur = data.value?.terms?.filter(x => !x.valid_to).pop() || {}
    try {
        await store.immoCall('saveImmoLoanTerm', { loan_id: Number(id.value), term: compact({
            valid_from: term.valid_from, rate_nominal: num(term.rate_nominal), initial_repayment_pct: num(term.initial_repayment_pct), fixed_rate_until: term.fixed_rate_until, instalment_amount: num(term.instalment_amount),
            interest_method_code: cur.interest_method_code, repayment_type_code: cur.repayment_type_code, instalment_interval_code: cur.instalment_interval_code, is_variable_rate: false, is_new_agreement: true,
        }) })
        term_open.value = false
        await load()
    } catch (e) { term_error.value = e }
}
watch(() => route.query.tab, v => { if (v && v !== tab.value) tab.value = v })
watch(tab, v => { if (route.query.tab !== v) router.replace({ query: { ...route.query, tab: v } }) })
watch(id, load)
onMounted(load)
</script>
