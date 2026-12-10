<!-- src/features/immo/components/billing/billing-step-prepay.vue -->
<!--
    Schritt 3 – Vorauszahlungen: Soll laut Vertrag und Ist aus dem Bankabgleich je Mieter, manuelle Korrektur mit Pflicht-Begründung
    (setSettlementPrepayCorrection), Vorschlag der neuen Vorauszahlung (§ 560 Abs. 4 BGB) und Korrekturen zwischen Mietern.
-->
<template>
    <div>
        <section-card :title="t('immo.bill.prepay.title')" icon="mdi-cash-check">
            <p class="immo-bill-step__intro">{{ t('immo.bill.prepay.intro') }}</p>
            <v-alert v-if="!work.calculated.value" type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.bill.prepay.not_calculated') }}</v-alert>
            <div v-if="!work.tenants.value.length" class="immo-bill-step__sub">{{ t('immo.bill.prepay.no_tenants') }}</div>
            <div v-else class="immo-bill-step__scroll">
                <v-table density="comfortable" class="immo-bill-prepay__table">
                    <thead>
                        <tr>
                            <th>{{ t('immo.bill.tenant') }}</th>
                            <th class="text-end">{{ t('immo.bill.prepay.target') }}</th>
                            <th class="text-end">{{ t('immo.bill.prepay.actual') }}</th>
                            <th class="text-end">{{ t('immo.bill.prepay.used') }}</th>
                            <th>{{ t('immo.bill.prepay.correction') }}</th>
                            <th />
                        </tr>
                    </thead>
                    <tbody>
                        <tr v-for="r in work.tenants.value" :key="r.id" :data-tenant="r.id">
                            <td><strong>{{ r.recipient_name }}</strong><div class="immo-bill-step__sub">{{ r.unit_label }} · {{ formatDate(r.use_from) }} – {{ formatDate(r.use_to) }}</div></td>
                            <td class="immo-bill-step__num">{{ money(r.prepay_target) }}</td>
                            <td class="immo-bill-step__num">{{ money(r.prepay_actual) }}</td>
                            <td class="immo-bill-step__num"><strong>{{ money(r.prepay_used) }}</strong><div v-if="r.prepay_mode_code" class="immo-bill-step__sub">{{ catLabel('prepayment_modes_immo', r.prepay_mode_code, r.prepay_mode_code) }}</div></td>
                            <td>
                                <template v-if="r.prepay_manual_corr">
                                    <strong>{{ formatMoney(r.prepay_manual_corr) }}</strong>
                                    <div class="immo-bill-step__sub">{{ r.prepay_manual_reason }}</div>
                                </template>
                                <span v-else class="immo-bill-step__sub">–</span>
                            </td>
                            <td class="immo-bill-prepay__actions">
                                <v-btn variant="tonal" size="small" prepend-icon="mdi-pencil-outline" class="immo-bill-touch" :disabled="!can_edit || corr_missing" data-bill="prepay-correct" @click="openCorrection(r)">{{ t('immo.bill.prepay.correct') }}</v-btn>
                            </td>
                        </tr>
                    </tbody>
                </v-table>
            </div>
            <v-alert v-if="corr_missing" type="info" variant="tonal" density="compact" class="mt-3">{{ t('immo.bill.prepay.correction_missing') }}</v-alert>
            <v-alert v-if="!can_edit" type="info" variant="tonal" density="compact" class="mt-3">{{ t('immo.bill.locked_hint') }}</v-alert>
        </section-card>

        <section-card :title="t('immo.bill.prepay.new_title')" icon="mdi-calendar-arrow-right" class="mt-4">
            <p class="immo-bill-step__intro">{{ t('immo.bill.prepay.new_intro') }}</p>
            <div v-if="!work.proposal.value.length" class="immo-bill-step__sub">{{ t('immo.bill.prepay.new_none') }}</div>
            <div v-else class="immo-bill-step__scroll">
                <v-table density="comfortable">
                    <thead><tr><th>{{ t('immo.bill.tenant') }}</th><th class="text-end">{{ t('immo.bill.prepay.monthly_now') }}</th><th class="text-end">{{ t('immo.bill.prepay.monthly_new') }}</th><th>{{ t('immo.bill.prepay.from') }}</th></tr></thead>
                    <tbody>
                        <tr v-for="p in work.proposal.value" :key="p.settlement_tenant_id">
                            <td>{{ p.recipient_name }}<div class="immo-bill-step__sub">{{ p.unit_label }}</div></td>
                            <td class="immo-bill-step__num">{{ formatMoney(p.monthly_current) }}</td>
                            <td class="immo-bill-step__num"><strong>{{ formatMoney(p.monthly_new) }}</strong></td>
                            <td>{{ formatDate(p.new_from) }}<div class="immo-bill-step__sub">{{ p.basis }}</div></td>
                        </tr>
                    </tbody>
                </v-table>
            </div>
            <div class="immo-bill-step__bar mt-3">
                <v-btn variant="tonal" prepend-icon="mdi-content-save-outline" class="immo-bill-touch" :disabled="!can_edit || !work.proposal.value.length" :loading="work.busy.value === 'apply_prepay'" @click="applyProposal">{{ t('immo.bill.prepay.apply') }}</v-btn>
                <span class="immo-bill-step__sub">{{ t('immo.bill.prepay.apply_hint') }}</span>
            </div>
        </section-card>

        <billing-adjustments />

        <billing-reason-dialog v-model="corr_open" :title="t('immo.bill.prepay.correct_title', { name: corr_row?.recipient_name || '' })" :text="t('immo.bill.prepay.correct_text')" :confirm="t('immo.save')"
            :busy="work.busy.value === 'prepay_corr'" :error="corr_error" :required="corr_amount !== '' && Number(corr_amount) !== 0" @confirm="saveCorrection">
            <template #fields>
                <v-text-field v-model="corr_amount" type="number" step="0.01" inputmode="decimal" :label="t('immo.bill.prepay.corr_amount')" :hint="t('immo.bill.prepay.corr_amount_hint')" persistent-hint suffix="€" class="mb-3" data-bill="corr-amount" />
            </template>
        </billing-reason-dialog>
    </div>
</template>

<script setup>
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import BillingReasonDialog from './billing-reason-dialog.vue'
import BillingAdjustments from './billing-adjustments.vue'
import { useSettlementWork } from './useSettlementWork.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import { isMissing } from './billing.lib.js'
import './billing-step.css'

const { t } = useI18n()
const work = useSettlementWork()
const can_edit = computed(() => work.editable.value && work.store.can('settlement.calculate'))
const money = (v) => (v === null || v === undefined ? '–' : formatMoney(v))

const corr_open = ref(false)
const corr_row = ref(null)
const corr_amount = ref('')
const corr_error = ref('')
const corr_missing = ref(false)

function openCorrection(r) { corr_row.value = r; corr_amount.value = r.prepay_manual_corr ?? ''; corr_error.value = ''; corr_open.value = true }
async function saveCorrection(reason) {
    corr_error.value = ''
    try {
        await work.run('prepay_corr', 'setSettlementPrepayCorrection', { settlement_tenant_id: corr_row.value.id, amount: corr_amount.value === '' ? 0 : corr_amount.value, reason }, { success: 'immo.bill.prepay.corrected', throwError: true })
        corr_open.value = false
    } catch (e) {
        if (isMissing(e)) { corr_missing.value = true; corr_open.value = false } else corr_error.value = work.store.errorText(e)
    }
}
async function applyProposal() {
    await work.run('apply_prepay', 'getPrepaymentProposal', { settlement_id: work.settlement_id.value, apply: true }, { success: 'immo.bill.prepay.applied' })
}
</script>

<style scoped>
.immo-bill-prepay__table { min-width: 700px; }
.immo-bill-prepay__actions { text-align: end; white-space: nowrap; }
</style>
