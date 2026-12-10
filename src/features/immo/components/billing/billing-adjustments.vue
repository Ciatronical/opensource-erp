<!-- src/features/immo/components/billing/billing-adjustments.vue -->
<!--
    Korrekturen der Abrechnung: Umbuchung von Kosten zwischen zwei Mietern (Paar, Summe null) und Einzelkorrekturen (Zuschlag, Abzug, Rundung),
    jeweils mit Pflicht-Begründung. Quelle und Aktionen: getSettlementAdjustments, saveSettlementAdjustmentPair, saveSettlementAdjustment (Fachpaket p9d).
-->
<template>
    <section-card :title="t('immo.bill.adj.title')" icon="mdi-swap-horizontal" class="mt-4">
        <template #actions>
            <v-btn variant="tonal" size="small" prepend-icon="mdi-plus" class="immo-bill-touch" :disabled="!can_edit || work.adjustments_missing.value" data-bill="adj-pair" @click="openPair">{{ t('immo.bill.adj.add_pair') }}</v-btn>
            <v-btn variant="tonal" size="small" prepend-icon="mdi-plus" class="immo-bill-touch" :disabled="!can_edit || work.adjustments_missing.value" @click="openSingle">{{ t('immo.bill.adj.add_single') }}</v-btn>
        </template>
        <p class="immo-bill-step__intro">{{ t('immo.bill.adj.intro') }}</p>
        <v-alert v-if="work.adjustments_missing.value" type="info" variant="tonal" density="compact">{{ t('immo.bill.adj.missing') }}</v-alert>
        <template v-else>
            <div v-if="!pairs.length && !singles.length" class="immo-bill-step__sub">{{ t('immo.bill.adj.none') }}</div>
            <ul class="immo-bill-list">
                <li v-for="p in pairs" :key="p.pair_key" class="immo-bill-list__item" data-adjust="pair">
                    <v-icon>mdi-swap-horizontal</v-icon>
                    <div class="immo-bill-list__text">
                        <strong>{{ formatMoney(p.amount) }}</strong> {{ t('immo.bill.adj.pair_text', { from: p.from?.recipient_name || '?', to: p.to?.recipient_name || '?' }) }}
                        <div class="immo-bill-step__sub">{{ p.reason }}<template v-if="p.cost_type_code"> · {{ catLabel('cost_types_immo', p.cost_type_code, p.cost_type_code) }}</template></div>
                    </div>
                    <v-btn icon="mdi-delete-outline" variant="text" size="small" class="immo-bill-touch" :aria-label="t('immo.delete')" :disabled="!can_edit" @click="remove({ pair_key: p.pair_key }, 'save_pair')" />
                </li>
                <li v-for="a in singles" :key="a.id" class="immo-bill-list__item" data-adjust="single">
                    <v-icon>mdi-tune-variant</v-icon>
                    <div class="immo-bill-list__text">
                        <strong>{{ formatMoney(a.amount) }}</strong> · {{ catLabel('adjustment_kinds_immo', a.adjustment_kind_code, a.adjustment_kind_code) }} · {{ a.recipient_name || '' }}
                        <div class="immo-bill-step__sub">{{ a.reason }}</div>
                    </div>
                    <v-btn icon="mdi-delete-outline" variant="text" size="small" class="immo-bill-touch" :aria-label="t('immo.delete')" :disabled="!can_edit" @click="remove({ id: a.id }, 'save_single')" />
                </li>
            </ul>
        </template>

        <billing-reason-dialog v-model="open" :title="mode === 'pair' ? t('immo.bill.adj.pair_title') : t('immo.bill.adj.single_title')" :confirm="t('immo.save')" :busy="work.busy.value === 'adjust'" :error="error"
            :disabled="!valid" @confirm="save">
            <template #fields>
                <template v-if="mode === 'pair'">
                    <v-select v-model="f.from" :items="tenant_items" item-title="title" item-value="value" :label="t('immo.bill.adj.from')" />
                    <v-select v-model="f.to" :items="tenant_items" item-title="title" item-value="value" :label="t('immo.bill.adj.to')" />
                </template>
                <template v-else>
                    <v-select v-model="f.kind" :items="kind_items" item-title="title" item-value="value" :label="t('immo.bill.adj.kind')" />
                    <v-select v-model="f.tenant" :items="tenant_items" item-title="title" item-value="value" :label="t('immo.bill.tenant')" />
                </template>
                <v-text-field v-model="f.amount" type="number" step="0.01" inputmode="decimal" :label="t('immo.bill.adj.amount')" :hint="mode === 'pair' ? t('immo.bill.adj.amount_pair_hint') : t('immo.bill.adj.amount_single_hint')" persistent-hint suffix="€" class="mb-3" />
            </template>
        </billing-reason-dialog>
    </section-card>
</template>

<script setup>
import { computed, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import BillingReasonDialog from './billing-reason-dialog.vue'
import { useSettlementWork } from './useSettlementWork.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { formatMoney } from '../../composables/useImmoFormat.js'
import './billing-step.css'

const { t } = useI18n()
const work = useSettlementWork()
const can_edit = computed(() => work.editable.value && work.store.can('settlement.calculate'))
const adj = computed(() => work.adjustments.value || {})
const pairs = computed(() => adj.value.pairs || [])
const singles = computed(() => adj.value.singles || [])
const tenant_items = computed(() => (adj.value.tenants || []).map(x => ({ value: x.settlement_tenant_id, title: `${x.recipient_name} · ${x.unit_label || ''}` })))
const kind_items = computed(() => (adj.value.adjustment_kinds || []).filter(k => !k.is_zero_sum).map(k => ({ value: k.code, title: catLabel('adjustment_kinds_immo', k.code, k.name) })))

const open = ref(false)
const mode = ref('pair')
const error = ref('')
const f = reactive({ from: null, to: null, kind: null, tenant: null, amount: '' })
const valid = computed(() => f.amount !== '' && Number(f.amount) !== 0 && (mode.value === 'pair' ? f.from && f.to && f.from !== f.to : f.kind && f.tenant))

function openPair() { mode.value = 'pair'; Object.assign(f, { from: null, to: null, amount: '' }); error.value = ''; open.value = true }
function openSingle() { mode.value = 'single'; Object.assign(f, { kind: null, tenant: null, amount: '' }); error.value = ''; open.value = true }
async function save(reason) {
    error.value = ''
    const sid = work.settlement_id.value
    try {
        if (mode.value === 'pair') await work.run('adjust', 'saveSettlementAdjustmentPair', { settlement_id: sid, from_settlement_tenant_id: f.from, to_settlement_tenant_id: f.to, amount: f.amount, reason }, { success: 'immo.bill.adj.saved', throwError: true })
        else await work.run('adjust', 'saveSettlementAdjustment', { settlement_id: sid, adjustment_kind_code: f.kind, settlement_tenant_id: f.tenant, amount: f.amount, reason }, { success: 'immo.bill.adj.saved', throwError: true })
        open.value = false
    } catch (e) {
        error.value = work.store.errorText(e)
    }
}
async function remove(ref_, which) {
    const sid = work.settlement_id.value
    await work.run('adjust', which === 'save_pair' ? 'saveSettlementAdjustmentPair' : 'saveSettlementAdjustment', { settlement_id: sid, ...ref_, delete: true }, { success: 'immo.bill.adj.deleted' })
}
</script>
