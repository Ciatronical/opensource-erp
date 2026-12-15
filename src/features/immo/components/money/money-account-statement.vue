<!-- src/features/immo/components/money/money-account-statement.vue -->
<!--
    Mietkonto eines Vertrags: Kontoauszug (Soll, Haben, Saldo), offene Posten mit Verzugstagen, Verrechnung nach § 366/367 BGB
    erklärt, Zahlungsvereinbarung, Mietminderungen und die Knöpfe Sollstellung hinzufügen, Mahnung vorbereiten, Minderung, Zahlungsplan.
    Wird von der Ansicht "Mietkonto" benutzt und kann in andere Vertragsansichten eingebettet werden.
    Props: contract_id (Zahl)
-->
<template>
    <div class="immo-money-acc">
        <v-progress-linear v-if="loading && !data" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="data">
            <div class="immo-money-acc__head">
                <div>
                    <div class="immo-money-acc__no">{{ data.contract?.no }}</div>
                    <div class="immo-money-acc__parties">{{ tenant_names }}</div>
                    <div v-if="data.contract?.unit" class="immo-money-acc__unit">{{ data.contract.unit }}</div>
                </div>
                <div class="immo-money-acc__btns">
                    <v-btn size="small" variant="tonal" prepend-icon="mdi-plus" :disabled="!store.can('charge.write')" @click="manual_open = true">{{ t('immo.money.account.add_charge') }}</v-btn>
                    <v-btn size="small" variant="tonal" prepend-icon="mdi-email-alert-outline" :disabled="!store.can('dunning.write') || !(Number(data.balance?.overdue) > 0)" :title="Number(data.balance?.overdue) > 0 ? '' : t('immo.money.account.no_dunning_needed')" :to="{ name: 'immo-money-dunning', query: { contract: String(contract_id) } }">{{ t('immo.money.account.prepare_dunning') }}</v-btn>
                    <v-btn size="small" variant="tonal" prepend-icon="mdi-calendar-clock" :disabled="!store.can('dunning.write')" @click="plan_open = true">{{ t('immo.money.account.plan') }}</v-btn>
                    <v-btn size="small" variant="tonal" prepend-icon="mdi-arrow-down-bold-box-outline" :disabled="!store.can('charge.write')" @click="reduction_open = true">{{ t('immo.money.account.reduction') }}</v-btn>
                </div>
            </div>

            <div class="immo-money-acc__kpis">
                <div class="immo-money-acc__kpi"><span>{{ t('immo.money.account.open') }}</span><strong><money-amount :value="data.balance?.open" /></strong></div>
                <div class="immo-money-acc__kpi" :class="{ 'immo-money-acc__kpi--bad': Number(data.balance?.overdue) > 0 }"><span>{{ t('immo.money.account.overdue') }}</span><strong><money-amount :value="data.balance?.overdue" /></strong></div>
                <div class="immo-money-acc__kpi"><span>{{ t('immo.money.account.credit') }}</span><strong><money-amount :value="data.balance?.credit" /></strong></div>
                <div v-if="data.plan" class="immo-money-acc__kpi"><span>{{ t('immo.money.account.next_rate') }}</span><strong><money-amount :value="data.plan.next_amount" /> · {{ formatDate(data.plan.next_due) }}</strong></div>
            </div>

            <v-alert v-if="threshold" type="warning" variant="tonal" class="mb-4" icon="mdi-gavel">
                <strong>{{ t('immo.money.account.law543_title') }}</strong><br>{{ t('immo.money.account.law543_text') }}
            </v-alert>

            <section-card :title="t('immo.money.account.statement')" icon="mdi-book-account-outline" plain class="mb-4">
                <template #actions>
                    <v-btn-toggle v-model="basis" mandatory density="compact" variant="outlined" divided @update:model-value="load">
                        <v-btn value="due" size="x-small">{{ t('immo.money.account.basis_due') }}</v-btn>
                        <v-btn value="period" size="x-small">{{ t('immo.money.account.basis_period') }}</v-btn>
                    </v-btn-toggle>
                </template>
                <p class="immo-money-acc__intro">{{ t('immo.money.account.text') }}</p>
                <div class="immo-money-acc__filter">
                    <v-text-field v-model="from" type="date" :label="t('immo.money.charges.from')" density="compact" hide-details @update:model-value="load" />
                    <v-text-field v-model="to" type="date" :label="t('immo.money.charges.to')" density="compact" hide-details @update:model-value="load" />
                </div>
                <div class="immo-money-acc__scroll">
                    <v-table density="compact">
                        <thead><tr><th>{{ t('immo.money.date') }}</th><th>{{ t('immo.money.account.booking') }}</th><th class="text-end">{{ t('immo.money.account.debit') }}</th><th class="text-end">{{ t('immo.money.account.credit_col') }}</th><th class="text-end">{{ t('immo.money.account.balance') }}</th><th /></tr></thead>
                        <tbody>
                            <tr v-for="(l, i) in data.lines" :key="i" :class="{ 'immo-money-acc__pay': l.type !== 'charge' }">
                                <td>{{ formatDate(l.date) }}</td>
                                <td>
                                    <v-icon size="small" class="mr-1">{{ l.type === 'charge' ? 'mdi-arrow-up-bold-outline' : 'mdi-arrow-down-bold-outline' }}</v-icon>
                                    {{ l.type === 'charge' ? kindLabel(l.kind) + ' · ' + l.text : (l.type === 'credit' ? t('immo.money.account.credit_line') : t('immo.money.account.payment')) + ' · ' + l.text }}
                                    <v-chip v-if="l.payer_role && l.payer_role !== 'tenant'" size="x-small" variant="tonal" class="ml-1">{{ catLabel('payer_roles_immo', l.payer_role, l.payer_role) }}</v-chip>
                                </td>
                                <td class="text-end"><money-amount :value="l.debit" :dash="false" /></td>
                                <td class="text-end"><money-amount :value="l.credit" :dash="false" /></td>
                                <td class="text-end"><money-amount :value="l.balance" /></td>
                                <td class="text-end">
                                    <v-btn v-if="l.payment_id && store.can('payment.book')" prepend-icon="mdi-undo" size="x-small" variant="text" :title="t('immo.money.undo')" @click="openUndo(l)">{{ t('immo.money.undo') }}</v-btn>
                                </td>
                            </tr>
                            <tr v-if="!data.lines.length"><td colspan="6" class="immo-money-acc__none">{{ t('immo.money.account.no_lines') }}</td></tr>
                        </tbody>
                    </v-table>
                </div>
            </section-card>

            <v-row>
                <v-col cols="12" md="7">
                    <section-card :title="t('immo.money.account.open_items')" icon="mdi-alert-circle-outline" plain>
                        <div v-if="!data.open_items.length" class="immo-money-acc__none">{{ t('immo.money.account.all_paid') }}</div>
                        <v-table v-else density="compact">
                            <thead><tr><th>{{ t('immo.money.plan.item') }}</th><th class="text-end">{{ t('immo.money.plan.due') }}</th><th class="text-end">{{ t('immo.money.account.late') }}</th><th class="text-end">{{ t('immo.money.account.open') }}</th></tr></thead>
                            <tbody>
                                <tr v-for="o in data.open_items" :key="o.charge_id">
                                    <td>{{ kindLabel(o.kind) }}</td>
                                    <td class="text-end">{{ formatDate(o.due_date) }}</td>
                                    <td class="text-end"><v-chip v-if="o.days_overdue > 0" size="x-small" variant="tonal" color="error">{{ t('immo.money.days_late', { n: o.days_overdue }) }}</v-chip></td>
                                    <td class="text-end"><money-amount :value="o.open" /></td>
                                </tr>
                            </tbody>
                        </v-table>
                    </section-card>
                </v-col>
                <v-col cols="12" md="5">
                    <section-card :title="t('immo.money.account.offset_title')" icon="mdi-scale-balance">
                        <p class="immo-money-acc__law-text">{{ t('immo.money.account.offset_1') }}</p>
                        <p class="immo-money-acc__law-text">{{ t('immo.money.account.offset_2') }}</p>
                        <p class="immo-money-acc__law-text">{{ t('immo.money.account.offset_3') }}</p>
                    </section-card>
                </v-col>
            </v-row>

            <section-card v-if="reductions.length" :title="t('immo.money.account.reductions')" icon="mdi-arrow-down-bold-box-outline" plain class="mt-4">
                <v-table density="compact">
                    <thead><tr><th>{{ t('immo.money.reduction.from') }}</th><th>{{ t('immo.money.reduction.to') }}</th><th>{{ t('immo.money.reduction.kind') }}</th><th class="text-end">{{ t('immo.money.amount') }}</th><th>{{ t('immo.money.status') }}</th><th /></tr></thead>
                    <tbody>
                        <tr v-for="r in reductions" :key="r.key">
                            <td>{{ formatDate(r.values.valid_from) }}</td>
                            <td>{{ r.values.valid_to ? formatDate(r.values.valid_to) : t('immo.money.open_end') }}</td>
                            <td>{{ r.labels.reduction_kind_code }}</td>
                            <td class="text-end">{{ r.values.reduction_kind_code === 'percent' ? formatPercent(r.values.percent) : formatMoney(r.values.fixed_amount) }}</td>
                            <td>{{ r.labels.status_code }}</td>
                            <td class="text-end"><v-btn v-if="r.values.status_code === 'announced'" size="x-small" variant="tonal" :loading="busy" @click="applyReduction(r.key)">{{ t('immo.money.reduction.apply') }}</v-btn></td>
                        </tr>
                    </tbody>
                </v-table>
            </section-card>
        </template>

        <money-manual-charge-dialog v-model="manual_open" :contract_id="contract_id" :contract_label="data?.contract?.no || ''" @saved="load" />
        <money-reduction-dialog v-model="reduction_open" :contract_id="contract_id" @done="load" />
        <money-plan-dialog v-model="plan_open" :contract_id="contract_id" @done="load" />
        <v-dialog v-model="undo_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.undo_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="undo_open = false" /></v-card-title>
                <v-card-text>
                    <v-text-field v-model="undo_reason" :label="t('immo.money.reason')" autofocus @keydown.enter="undo" />
                    <p class="immo-money-acc__law-text">{{ t('immo.money.undo_hint') }}</p>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="undo_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" :disabled="undo_reason.trim().length < 3" @click="undo">{{ t('immo.money.undo') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import MoneyAmount from './money-amount.vue'
import MoneyManualChargeDialog from './money-manual-charge-dialog.vue'
import MoneyReductionDialog from './money-reduction-dialog.vue'
import MoneyPlanDialog from './money-plan-dialog.vue'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import { catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { kindLabel, useMoneyRun } from '../../composables/useMoney.js'

const props = defineProps({ contract_id: { type: Number, required: true } })
const emit = defineEmits(['loaded'])
const { t } = useI18n()
const { store, busy, run } = useMoneyRun()
const data = ref(null)
const loading = ref(false)
const error = ref(null)
const basis = ref('due')
const from = ref('')
const to = ref('')
const reductions = ref([])
const threshold = ref(false)
const manual_open = ref(false)
const reduction_open = ref(false)
const plan_open = ref(false)
const undo_open = ref(false)
const undo_line = ref(null)
const undo_reason = ref('')

const tenant_names = computed(() => (data.value?.contract?.parties || []).filter(p => p.role !== 'landlord').map(p => p.name).join(', '))

async function load() {
    loading.value = true
    error.value = null
    try {
        const calls = [
            { fn: 'immo_api_account_statement', payload: { contract_id: props.contract_id, basis: basis.value, from: from.value || undefined, to: to.value || undefined } },
            { fn: 'entityList', payload: { entity: 'rent_reductions_immo', filter: [{ column: 'contract_id', op: 'eq', value: props.contract_id }], limit: 50, columns: ['reduction_kind_code', 'percent', 'fixed_amount', 'valid_from', 'valid_to', 'status_code'] } },
        ]
        if (store.can('dunning.write')) calls.push({ fn: 'immo_api_dunning_proposals', payload: { contract_id: props.contract_id } })
        const res = await store.immoBatch(calls)
        data.value = res[0]
        reductions.value = (res[1].rows || []).map(r => ({ ...r, labels: Array.isArray(r.labels) ? {} : r.labels, values: Array.isArray(r.values) ? {} : r.values }))
        threshold.value = !!res[2]?.items?.[0]?.arrears?.threshold_reached
        emit('loaded', data.value)
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
function openUndo(l) { undo_line.value = l; undo_reason.value = t('immo.money.account.undo_default'); undo_open.value = true }
async function undo() {
    const res = await run('immo_api_payment_unbook', { payment_id: undo_line.value.payment_id, reason: undo_reason.value.trim() }, t('immo.money.undone'))
    if (res) { undo_open.value = false; await load() }
}
async function applyReduction(id) {
    const res = await run('immo_api_rent_reduction_apply', { rent_reduction_id: id }, t('immo.money.reduction.applied'))
    if (res) await load()
}
watch(() => props.contract_id, load)
onMounted(() => { ['payer_roles_immo', 'charge_kinds_immo', 'reduction_kinds_immo', 'reduction_bases_immo', 'payment_plan_kinds_immo'].forEach(ensureCatalog); load() })
defineExpose({ reload: load })
</script>

<style scoped>
.immo-money-acc__head { display: flex; flex-wrap: wrap; justify-content: space-between; gap: var(--oserp-gap-lg); margin-bottom: var(--oserp-gap-lg); }
.immo-money-acc__no { font-size: 1.125rem; font-weight: 600; }
.immo-money-acc__unit { font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-money-acc__btns { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); align-items: flex-start; }
.immo-money-acc__kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(170px, 1fr)); gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-lg); }
.immo-money-acc__kpi { display: flex; flex-direction: column; padding: var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); }
.immo-money-acc__kpi span { font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-acc__kpi strong { font-size: 1.25rem; }
.immo-money-acc__kpi--bad { border-color: rgb(var(--v-theme-error)); }
.immo-money-acc__intro { margin: var(--oserp-gap) var(--oserp-gap-lg) 0; font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-money-acc__filter { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); padding: var(--oserp-gap) var(--oserp-gap-lg); }
.immo-money-acc__filter > * { max-width: 200px; }
.immo-money-acc__scroll { overflow-x: auto; }
.immo-money-acc__pay td { background: var(--oserp-surface-soft); }
.immo-money-acc__none { padding: var(--oserp-gap-lg); color: var(--oserp-text-muted); text-align: center; }
.immo-money-acc__law-text { margin: 0 0 var(--oserp-gap); font-size: 0.875rem; }
</style>
