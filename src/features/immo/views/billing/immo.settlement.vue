<!-- src/features/immo/views/billing/immo.settlement.vue -->
<!--
    Arbeitsplatz einer Nebenkostenabrechnung: ein Ablauf mit sichtbarem Fortschritt (Vollständigkeit, Kosten, Vorauszahlungen, Berechnen, Rechtsprüfung,
    Festschreiben, Mieterabrechnungen). Jeder Schritt ist jederzeit anspringbar. Alle Zahlen, Befunde und Zustände kommen aus der Datenbank.
-->
<template>
    <div class="immo-set">
        <page-header :title="head_title" :subtitle="subtitle" :back-to="{ name: 'immo-billing' }" :back-label="t('immo.bill.work.back')">
            <billing-status-chip v-if="work.head.value" :code="work.head.value.status_code" :name="work.head.value.status_name" />
            <v-chip v-if="work.head.value?.version_no > 1" size="small" variant="outlined" prepend-icon="mdi-source-branch">{{ t('immo.bill.work.version', { n: work.head.value.version_no }) }}</v-chip>
            <v-chip v-if="work.head.value?.is_imported" size="small" variant="outlined" prepend-icon="mdi-history">{{ t('immo.bill.list.imported') }}</v-chip>
            <template #actions>
                <v-btn variant="tonal" prepend-icon="mdi-refresh" class="immo-bill-touch" :loading="work.loading.value" @click="work.load({ quiet: true })">{{ t('immo.refresh') }}</v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="work.loading.value && !work.head.value" indeterminate />
        <v-alert v-else-if="work.error.value" type="error" variant="tonal" data-bill="load-error">
            {{ work.store.errorText(work.error.value) }}
            <div class="mt-2"><v-btn size="small" variant="tonal" class="immo-bill-touch" @click="work.load()">{{ t('immo.retry') }}</v-btn></div>
        </v-alert>
        <template v-else-if="work.head.value">
            <section-card class="immo-set__summary" :title="t('immo.bill.work.summary')" icon="mdi-chart-box-outline">
                <div class="immo-set__facts">
                    <div v-for="x in facts" :key="x.key" class="immo-set__fact" :data-fact="x.key"><span class="immo-bill-step__sub">{{ t(`immo.bill.sum.${x.key}`) }}</span><strong>{{ work.calculated.value && x.value != null ? formatMoney(x.value) : '–' }}</strong></div>
                </div>
                <div class="immo-set__meta">
                    <template v-if="work.head.value.deadline_on">
                        <billing-ampel :ampel="ampel" :days_left="days_left" />
                        <span class="immo-bill-step__sub">{{ t('immo.bill.list.deadline', { date: formatDate(work.head.value.deadline_on) }) }}</span>
                    </template>
                    <v-btn v-if="group_link" :to="group_link" variant="text" size="small" append-icon="mdi-chevron-right" class="immo-set__link immo-bill-touch">{{ t('immo.bill.work.to_house') }}</v-btn>
                </div>
                <v-alert v-if="next" type="info" variant="tonal" density="compact" icon="mdi-arrow-right-bold-circle-outline" class="mt-3" data-bill="next">
                    <strong>{{ t('immo.bill.work.next') }}:</strong> {{ t(`immo.bill.next.${next.key}`) }}
                    <v-btn v-if="next.step !== work.step.value" size="small" variant="text" class="immo-bill-touch" @click="work.goStep(next.step)">{{ t('immo.bill.work.go') }}</v-btn>
                </v-alert>
            </section-card>

            <billing-stepper :steps="steps" :active="work.step.value" @select="work.goStep($event)" />

            <component :is="step_component" :key="work.step.value" />
        </template>
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { formatDate, formatMoney, immoEntityRoute } from '../../composables/useImmoFormat.js'
import { provideSettlementWork } from '../../components/billing/useSettlementWork.js'
import { daysUntil, lightToAmpel } from '../../components/billing/billing.lib.js'
import BillingAmpel from '../../components/billing/billing-ampel.vue'
import BillingStatusChip from '../../components/billing/billing-status-chip.vue'
import BillingStepper from '../../components/billing/billing-stepper.vue'
import StepCheck from '../../components/billing/billing-step-check.vue'
import StepCosts from '../../components/billing/billing-step-costs.vue'
import StepPrepay from '../../components/billing/billing-step-prepay.vue'
import StepResult from '../../components/billing/billing-step-result.vue'
import StepReview from '../../components/billing/billing-step-review.vue'
import StepFinalize from '../../components/billing/billing-step-finalize.vue'
import StepTenants from '../../components/billing/billing-step-tenants.vue'
import '../../components/billing/billing-step.css'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const settlement_id = computed(() => Number(route.params.id))
const work = provideSettlementWork(settlement_id)

const COMPONENTS = { check: StepCheck, costs: StepCosts, prepay: StepPrepay, result: StepResult, review: StepReview, finalize: StepFinalize, tenants: StepTenants }
const KEYS = Object.keys(COMPONENTS)
const step_component = computed(() => COMPONENTS[work.step.value] || StepCheck)

const head_title = computed(() => work.head.value?.billing_group_name || t('immo.bill.work.title'))
const subtitle = computed(() => work.head.value ? `${formatDate(work.head.value.period_from)} – ${formatDate(work.head.value.period_to)}` : '')
const facts = computed(() => {
    const h = work.head.value
    return [
        { key: 'costs', value: h.total_costs }, { key: 'tenant_share', value: h.total_tenant_share }, { key: 'landlord_share', value: h.total_landlord_share },
        { key: 'prepaid', value: h.total_prepayments }, { key: 'balance', value: h.total_balance },
    ]
})
const days_left = computed(() => daysUntil(work.head.value?.deadline_on))
/** Ampel der Frist: schlechtester Stand der Mieterzeilen aus getSettlementDeadlines (Schwellen entscheidet die Datenbank) */
const ampel = computed(() => {
    const rows = work.deadline_rows.value
    if (work.locked.value && work.tenants.value.length && work.tenants.value.every(r => r.delivered_on)) return 'done'
    const order = ['red', 'yellow', 'green']
    const worst = rows.map(r => lightToAmpel(r.light)).sort((a, b) => order.indexOf(a) - order.indexOf(b))[0]
    return worst || 'green'
})
const group_link = computed(() => work.head.value?.billing_group_id ? immoEntityRoute('billing_groups_immo', work.head.value.billing_group_id) : null)

/** Zustand der Schritte aus den Werten der Datenbank; wählbar bleibt jeder Schritt */
const steps = computed(() => {
    const pre = work.precheck.value || {}
    const calc = work.calculated.value
    const states = {
        check: pre.can_calculate ? ((pre.counts?.warning || pre.counts?.blocking) ? 'warn' : 'done') : 'warn',
        costs: work.cost_items.value.length ? 'done' : 'todo',
        prepay: calc ? 'done' : 'idle',
        result: calc ? 'done' : 'todo',
        review: !calc ? 'idle' : (work.blocking.value.length || work.to_confirm.value.length) ? 'warn' : 'done',
        finalize: work.locked.value ? 'done' : 'idle',
        tenants: work.locked.value ? (work.tenants.value.length && work.tenants.value.every(r => r.delivered_on) ? 'done' : 'todo') : 'idle',
    }
    return KEYS.map(key => ({ key, state: states[key] }))
})

/** Der nächste sinnvolle Schritt als Hinweis (erster nicht erledigter, sonst nichts) */
const next = computed(() => {
    if (!work.head.value) return null
    if (!work.locked.value) {
        if (!work.precheck.value?.can_calculate) return { key: 'check', step: 'check' }
        if (!work.calculated.value) return { key: 'calculate', step: 'result' }
        if (work.blocking.value.length || work.to_confirm.value.length) return { key: 'review', step: 'review' }
        return { key: 'finalize', step: 'finalize' }
    }
    if (work.tenants.value.some(r => !r.delivered_on)) return { key: 'deliver', step: 'tenants' }
    return null
})

watch(() => work.step.value, (s) => { if (route.query.step !== s) router.replace({ query: { ...route.query, step: s } }) })
watch(settlement_id, () => { work.load() })
onMounted(async () => {
    const q = String(route.query.step || '')
    await work.load()
    if (KEYS.includes(q)) work.step.value = q
    else if (work.locked.value) work.step.value = 'tenants'
    else if (next.value) work.step.value = next.value.step
})
</script>

<style scoped>
.immo-set { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.immo-set__facts { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: var(--oserp-gap); }
.immo-set__fact { display: flex; flex-direction: column; }
.immo-set__fact strong { font-size: 1.125rem; font-variant-numeric: tabular-nums; }
.immo-set__meta { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap); }
.immo-set__link { margin-inline-start: auto; }
</style>
