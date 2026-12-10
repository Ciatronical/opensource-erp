<!-- src/features/immo/components/billing/billing-compare-table.vue -->
<!-- Vergleich zweier Abrechnungen je Mieter und Kostenart (Antwort von compareSettlements). Props: compare, label -->
<template>
    <div>
        <h4 class="immo-bill-cmp__h">{{ label }}</h4>
        <div class="immo-bill-step__scroll">
            <v-table density="compact" class="immo-bill-cmp__table">
                <thead><tr><th>{{ t('immo.bill.tenant') }}</th><th class="text-end">{{ t('immo.bill.compare.now') }}</th><th class="text-end">{{ t('immo.bill.compare.other') }}</th><th class="text-end">{{ t('immo.bill.compare.diff') }}</th></tr></thead>
                <tbody>
                    <tr v-for="(r, i) in compare.tenants || []" :key="i">
                        <td>{{ r.recipient_name || catLabel('recipient_kinds_immo', r.recipient_kind_code, '') }}<div class="immo-bill-step__sub">{{ r.unit_label }}</div></td>
                        <td class="immo-bill-step__num">{{ formatMoney(r.total_costs) }}</td>
                        <td class="immo-bill-step__num">{{ formatMoney(r.other_total_costs) }}</td>
                        <td class="immo-bill-step__num" :class="{ 'immo-bill-cmp__diff': Number(r.diff_total_costs) !== 0 }">{{ signed(r.diff_total_costs) }}<span v-if="r.change_pct !== null && r.change_pct !== undefined" class="immo-bill-step__sub"> ({{ signed(r.change_pct, true) }})</span></td>
                    </tr>
                </tbody>
            </v-table>
        </div>
        <div v-if="(compare.cost_types || []).length" class="immo-bill-step__scroll mt-3">
            <v-table density="compact" class="immo-bill-cmp__table">
                <thead><tr><th>{{ t('immo.bill.costs.col_type') }}</th><th class="text-end">{{ t('immo.bill.compare.now') }}</th><th class="text-end">{{ t('immo.bill.compare.other') }}</th><th class="text-end">{{ t('immo.bill.compare.diff') }}</th></tr></thead>
                <tbody>
                    <tr v-for="c in compare.cost_types" :key="c.cost_type_code">
                        <td>{{ catLabel('cost_types_immo', c.cost_type_code, c.cost_type_code) }}</td>
                        <td class="immo-bill-step__num">{{ formatMoney(c.gross_total) }}</td>
                        <td class="immo-bill-step__num">{{ formatMoney(c.other_gross_total) }}</td>
                        <td class="immo-bill-step__num" :class="{ 'immo-bill-cmp__diff': Number(c.diff) !== 0 }">{{ signed(c.diff) }}</td>
                    </tr>
                </tbody>
            </v-table>
        </div>
    </div>
</template>

<script setup>
import { useI18n } from 'vue-i18n'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import './billing-step.css'

defineProps({ compare: { type: Object, required: true }, label: { type: String, default: '' } })
const { t } = useI18n()
const signed = (v, pct = false) => {
    if (v === null || v === undefined) return '–'
    const n = Number(v)
    const s = pct ? formatNumber(Math.abs(n), 1) + ' %' : formatMoney(Math.abs(n))
    return (n > 0 ? '+' : n < 0 ? '−' : '') + s
}
</script>

<style scoped>
.immo-bill-cmp__h { margin: 0 0 var(--oserp-gap-sm); font-size: 1rem; }
.immo-bill-cmp__table { min-width: 480px; }
.immo-bill-cmp__diff { font-weight: 600; }
</style>
