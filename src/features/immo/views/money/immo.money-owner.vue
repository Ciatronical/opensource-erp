<!-- src/features/immo/views/money/immo.money-owner.vue -->
<!--
    Eigentümerabrechnung und Verwalterhonorar (für Kunden mit Fremdverwaltung): Zeitraum wählen, Abrechnung berechnen
    (Einnahmen, Kosten, Honorar, Auszahlung), Status Entwurf, Freigegeben, Versendet, Ausgezahlt; Honorar je Verwaltungsvertrag.
    Grundlage ist die Ergebnisrechnung auf Zuflussbasis; das Honorar folgt der Regel des Verwaltungsvertrags.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.money.owner.title')" :subtitle="t('immo.money.owner.subtitle')" />
        <money-tabs />

        <money-owner-gate>
            <v-alert v-if="!store.can('owner_statement.write')" type="warning" variant="tonal">{{ t('immo.money.no_right') }}</v-alert>
            <template v-else>
                <section-card :title="t('immo.money.owner.statement')" icon="mdi-account-cash-outline">
                    <v-row density="compact">
                        <v-col cols="6" md="3"><v-text-field v-model="from" type="date" :label="t('immo.money.charges.from')" hide-details /></v-col>
                        <v-col cols="6" md="3"><v-text-field v-model="to" type="date" :label="t('immo.money.charges.to')" hide-details /></v-col>
                        <v-col cols="12" md="4" class="immo-money-ow__btn"><v-btn color="primary" variant="flat" prepend-icon="mdi-calculator-variant-outline" :loading="busy" :disabled="!from || !to" @click="calc">{{ t('immo.money.owner.calc') }}</v-btn></v-col>
                    </v-row>
                    <p class="immo-money-ow__hint">{{ t('immo.money.owner.hint') }}</p>

                    <v-progress-linear v-if="loading" indeterminate />
                    <template v-if="statement?.statement">
                        <div class="immo-money-ow__head">
                            <div>
                                <strong>{{ formatDate(statement.statement.period_from) }} – {{ formatDate(statement.statement.period_to) }}</strong>
                                <v-chip size="x-small" variant="tonal" class="ml-2">{{ catLabel('owner_statement_statuses_immo', statement.statement.status_code, statement.statement.status_code) }}</v-chip>
                            </div>
                            <div class="immo-money-ow__status">
                                <v-btn v-for="s in next_status" :key="s" size="small" variant="tonal" :loading="busy" @click="s === 'final' ? (confirm_final = true) : setStatus(s)">{{ t(`immo.money.owner.set_${s}`) }}</v-btn>
                            </div>
                        </div>
                        <v-table density="compact">
                            <thead><tr><th>{{ t('immo.money.profit.category') }}</th><th class="text-end">{{ t('immo.money.amount') }}</th></tr></thead>
                            <tbody>
                                <tr v-for="l in statement.lines" :key="l.id"><td>{{ l.description }}</td><td class="text-end"><money-amount :value="l.amount" signed /></td></tr>
                            </tbody>
                            <tfoot>
                                <tr><th>{{ t('immo.money.owner.opening') }}</th><th class="text-end"><money-amount :value="statement.statement.opening_balance" /></th></tr>
                                <tr><th>{{ t('immo.money.owner.income') }}</th><th class="text-end"><money-amount :value="statement.statement.income_total" /></th></tr>
                                <tr><th>{{ t('immo.money.owner.cost') }}</th><th class="text-end"><money-amount :value="statement.statement.cost_total" /></th></tr>
                                <tr><th>{{ t('immo.money.owner.fee') }}</th><th class="text-end"><money-amount :value="statement.statement.fee_total" /></th></tr>
                                <tr class="immo-money-ow__payout"><th>{{ t('immo.money.owner.payout') }}</th><th class="text-end"><money-amount :value="statement.statement.payout_amount" /></th></tr>
                                <tr><th>{{ t('immo.money.owner.closing') }}</th><th class="text-end"><money-amount :value="statement.statement.closing_balance" /></th></tr>
                            </tfoot>
                        </v-table>
                    </template>
                    <p v-else-if="!loading" class="immo-money-ow__hint">{{ t('immo.money.owner.none') }}</p>
                </section-card>

                <v-dialog v-model="confirm_final" max-width="480">
                    <v-card>
                        <v-card-title class="d-flex align-center">{{ t('immo.money.owner.final_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="confirm_final = false" /></v-card-title>
                        <v-card-text>{{ t('immo.money.owner.final_text') }}</v-card-text>
                        <v-card-actions>
                            <v-spacer />
                            <v-btn variant="text" @click="confirm_final = false">{{ t('immo.cancel') }}</v-btn>
                            <v-btn color="primary" variant="flat" :loading="busy" @click="confirm_final = false; setStatus('final')">{{ t('immo.money.owner.set_final') }}</v-btn>
                        </v-card-actions>
                    </v-card>
                </v-dialog>

                <section-card :title="t('immo.money.owner.fee_title')" icon="mdi-percent-outline" class="mt-4">
                    <p class="immo-money-ow__hint">{{ t('immo.money.owner.fee_hint') }}</p>
                    <v-row density="compact">
                        <v-col cols="12" md="6"><money-contract-picker v-model="fee_contract" :label="t('immo.money.owner.fee_contract')" /></v-col>
                        <v-col cols="6" md="3"><v-text-field v-model="from" type="date" :label="t('immo.money.charges.from')" hide-details /></v-col>
                        <v-col cols="6" md="3"><v-text-field v-model="to" type="date" :label="t('immo.money.charges.to')" hide-details /></v-col>
                    </v-row>
                    <v-btn variant="tonal" prepend-icon="mdi-calculator-variant-outline" class="mt-3" :loading="busy" :disabled="!fee_contract || !from || !to" @click="calcFee">{{ t('immo.money.owner.fee_calc') }}</v-btn>
                    <div v-if="fee" class="immo-money-ow__fee">
                        <v-alert v-if="!fee.rule_id" type="info" variant="tonal" density="compact">{{ t('immo.money.owner.fee_no_rule') }}</v-alert>
                        <v-table v-else density="compact">
                            <tbody>
                                <tr><td>{{ t('immo.money.owner.fee_basis') }}</td><td class="text-end"><money-amount :value="fee.basis_amount" /> ({{ catLabel('fee_bases_immo', fee.basis_code, fee.basis_code) }})</td></tr>
                                <tr><td>{{ t('immo.money.owner.fee_rate') }}</td><td class="text-end">{{ fee.rate !== null && fee.rate !== undefined ? formatPercent(fee.rate) : '–' }}</td></tr>
                                <tr><td>{{ t('immo.money.owner.fee_net') }}</td><td class="text-end"><money-amount :value="fee.fee_net" /></td></tr>
                                <tr><td>{{ t('immo.money.owner.fee_tax') }}</td><td class="text-end"><money-amount :value="fee.fee_tax" /></td></tr>
                                <tr><th>{{ t('immo.money.owner.fee_gross') }}</th><th class="text-end"><money-amount :value="fee.fee_gross" /></th></tr>
                            </tbody>
                        </v-table>
                    </div>
                </section-card>
            </template>
        </money-owner-gate>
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
import MoneyContractPicker from '../../components/money/money-contract-picker.vue'
import { formatDate, formatPercent } from '../../composables/useImmoFormat.js'
import { catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { useMoneyRun, yearEnd, yearStart } from '../../composables/useMoney.js'

const { t } = useI18n()
const { store, busy, run } = useMoneyRun()
const last_year = new Date().getFullYear() - 1
const from = ref(yearStart(last_year))
const to = ref(yearEnd(last_year))
const statement = ref(null)
const loading = ref(false)
const fee_contract = ref(null)
const fee = ref(null)
const confirm_final = ref(false)
const next_status = computed(() => ({ draft: ['final'], final: ['sent'], sent: ['paid'] }[statement.value?.statement?.status_code] || []))

async function loadLatest() {
    if (!store.owner_id) return
    loading.value = true
    try {
        statement.value = await store.immoCall('immo_api_owner_statement_get', { owner_id: store.owner_id })
        if (statement.value?.statement?.period_from) { from.value = statement.value.statement.period_from; to.value = statement.value.statement.period_to }
    } catch (e) {
        statement.value = null
        if (!['IMMO_NOT_FOUND'].includes(e.code)) store.showError(e)
    } finally {
        loading.value = false
    }
}
async function calc() {
    const res = await run('immo_api_owner_statement_save', { owner_id: store.owner_id, period_from: from.value, period_to: to.value }, t('immo.money.owner.calculated'))
    if (res) statement.value = await store.immoCall('immo_api_owner_statement_get', { statement_id: res.statement_id })
}
async function setStatus(status_code) {
    const res = await run('immo_api_owner_statement_save', { statement_id: statement.value.statement.id, status_code }, t('immo.money.saved'))
    if (res) statement.value = await store.immoCall('immo_api_owner_statement_get', { statement_id: statement.value.statement.id })
}
async function calcFee() {
    fee.value = await run('immo_api_management_fee', { contract_id: fee_contract.value, from: from.value, to: to.value })
}
watch(() => store.owner_id, loadLatest)
onMounted(() => { ensureCatalog('owner_statement_statuses_immo'); ensureCatalog('fee_bases_immo'); loadLatest() })
</script>

<style scoped>
.immo-money-ow__hint { margin: var(--oserp-gap) 0; font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-money-ow__btn { display: flex; align-items: center; }
.immo-money-ow__head { display: flex; flex-wrap: wrap; justify-content: space-between; gap: var(--oserp-gap); margin: var(--oserp-gap) 0; }
.immo-money-ow__status { display: flex; gap: var(--oserp-gap-sm); }
.immo-money-ow__payout th { font-size: 1.0625rem; }
.immo-money-ow__fee { margin-top: var(--oserp-gap); }
</style>
