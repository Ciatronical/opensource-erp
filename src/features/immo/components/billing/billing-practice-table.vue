<!-- src/features/immo/components/billing/billing-practice-table.vue -->
<!-- Vergleich "rechtlich geprüfte Rechnung" gegen "bisherige Praxis" je Mieter und Kostenart (Antwort von compareSettlementPractice). Props: compare, label -->
<template>
    <div data-bill="practice-table">
        <h4 class="immo-bill-cmp__h">{{ label }}</h4>
        <div class="immo-bill-step__scroll">
            <v-table density="compact" class="immo-bill-cmp__table">
                <thead><tr><th>{{ t('immo.bill.tenant') }}</th><th class="text-end">{{ t('immo.bill.compare.now') }}</th><th class="text-end">{{ t('immo.bill.compare.practice_label') }}</th><th class="text-end">{{ t('immo.bill.compare.diff') }}</th></tr></thead>
                <tbody>
                    <template v-for="r in compare.tenants || []" :key="r.settlement_tenant_id">
                        <tr>
                            <td>{{ r.name }}<div class="immo-bill-step__sub">{{ r.unit_label }}</div></td>
                            <td class="immo-bill-step__num">{{ formatMoney(r.legal_result) }}</td>
                            <td class="immo-bill-step__num">{{ formatMoney(r.replica_result) }}</td>
                            <td class="immo-bill-step__num" :class="{ 'immo-bill-cmp__diff': Number(r.diff) !== 0 }">{{ signed(r.diff) }}</td>
                        </tr>
                        <tr v-for="l in (r.lines || []).filter(x => Number(x.diff) !== 0)" :key="r.settlement_tenant_id + l.cost_type_code" class="immo-bill-cmp__line">
                            <td class="immo-bill-step__sub">↳ {{ l.cost_type_name || l.cost_type_code }}</td>
                            <td class="immo-bill-step__num immo-bill-step__sub">{{ formatMoney(l.legal_amount) }}</td>
                            <td class="immo-bill-step__num immo-bill-step__sub">{{ formatMoney(l.replica_amount) }}</td>
                            <td class="immo-bill-step__num immo-bill-step__sub">{{ signed(l.diff) }}</td>
                        </tr>
                    </template>
                </tbody>
                <tfoot v-if="compare.totals"><tr><th>{{ t('immo.bill.costs.sum') }}</th><th class="immo-bill-step__num">{{ formatMoney(compare.totals.legal_result) }}</th><th class="immo-bill-step__num">{{ formatMoney(compare.totals.replica_result) }}</th><th class="immo-bill-step__num">{{ signed(compare.totals.diff) }}</th></tr></tfoot>
            </v-table>
        </div>
        <p v-if="!(compare.tenants || []).some(r => Number(r.diff) !== 0)" class="immo-bill-step__sub mt-2">{{ t('immo.bill.compare.same') }}</p>
    </div>
</template>

<script setup>
import { useI18n } from 'vue-i18n'
import { formatMoney } from '../../composables/useImmoFormat.js'
import './billing-step.css'

defineProps({ compare: { type: Object, required: true }, label: { type: String, default: '' } })
const { t } = useI18n()
const signed = (v) => { if (v === null || v === undefined) return '–'; const n = Number(v); return (n > 0 ? '+' : n < 0 ? '−' : '') + formatMoney(Math.abs(n)) }
</script>

<style scoped>
.immo-bill-cmp__h { margin: 0 0 var(--oserp-gap-sm); font-size: 1rem; }
.immo-bill-cmp__table { min-width: 480px; }
.immo-bill-cmp__diff { font-weight: 600; }
</style>
