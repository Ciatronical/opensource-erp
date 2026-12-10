<!-- src/features/immo/components/money/money-plan-table.vue -->
<!--
    Abgleich einer Zahlung mit dem Vertrag: je Posten Soll (offen vorher), Zahlung (Ist), Rest danach.
    Miete und Nebenkosten-Vorauszahlung stehen getrennt. Der Rest der Zahlung steht als eigene Zeile (Guthaben/offen).
    Props: plan (Plan der Datenbank: lines[], amount, allocated, remainder), editable (Beträge je Zeile änderbar)
-->
<template>
    <div class="immo-money-plan">
        <v-table density="compact" class="immo-money-plan__table">
            <thead>
                <tr>
                    <th>{{ t('immo.money.plan.item') }}</th>
                    <th class="text-end">{{ t('immo.money.plan.due') }}</th>
                    <th class="text-end">{{ t('immo.money.plan.soll') }}</th>
                    <th class="text-end">{{ t('immo.money.plan.ist') }}</th>
                    <th class="text-end">{{ t('immo.money.plan.rest') }}</th>
                </tr>
            </thead>
            <tbody>
                <tr v-for="(l, i) in lines" :key="i" :class="{ 'immo-money-plan__extra': l.designated === false && l.allocation_kind === 'charge' }">
                    <td>
                        {{ kindLabel(l.kind) }}
                        <span v-if="l.period_from" class="immo-money-plan__period">{{ periodLabel(l.period_from, l.period_to) }}</span>
                    </td>
                    <td class="text-end">{{ l.due_date ? formatDate(l.due_date) : '' }}</td>
                    <td class="text-end"><money-amount :value="l.open_before" /></td>
                    <td class="text-end">
                        <v-text-field v-if="editable && l.charge_id" :model-value="l.amount" density="compact" hide-details type="number" step="0.01" min="0" class="immo-money-plan__input" :aria-label="t('immo.money.plan.ist')" @update:model-value="$emit('amount', { index: i, value: $event })" />
                        <money-amount v-else :value="l.amount" />
                    </td>
                    <td class="text-end"><money-amount v-if="l.charge_id" :value="l.open_after" /></td>
                </tr>
            </tbody>
            <tfoot>
                <tr>
                    <th colspan="2">{{ t('immo.money.plan.sum') }}</th>
                    <th class="text-end"><money-amount :value="sum_soll" /></th>
                    <th class="text-end"><money-amount :value="sum_ist" /></th>
                    <th class="text-end"><money-amount :value="sum_rest" /></th>
                </tr>
            </tfoot>
        </v-table>
        <p class="immo-money-plan__diff" :class="{ 'immo-money-plan__diff--warn': Math.abs(diff) > 0.004 }">
            <v-icon size="small">{{ Math.abs(diff) > 0.004 ? 'mdi-alert-outline' : 'mdi-check-circle-outline' }}</v-icon>
            <span v-if="Math.abs(diff) <= 0.004">{{ t('immo.money.plan.exact') }}</span>
            <span v-else-if="diff > 0">{{ t('immo.money.plan.over', { amount: formatMoney(diff) }) }}</span>
            <span v-else>{{ t('immo.money.plan.under', { amount: formatMoney(-diff) }) }}</span>
        </p>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import MoneyAmount from './money-amount.vue'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import { kindLabel, periodLabel } from '../../composables/useMoney.js'

const props = defineProps({ plan: { type: Object, default: null }, editable: Boolean })
defineEmits(['amount'])
const { t } = useI18n()
const lines = computed(() => props.plan?.lines || [])
const charge_lines = computed(() => lines.value.filter(l => l.charge_id))
const sum_soll = computed(() => charge_lines.value.reduce((s, l) => s + Number(l.open_before || 0), 0))
const sum_ist = computed(() => lines.value.reduce((s, l) => s + Number(l.amount || 0), 0))
const sum_rest = computed(() => charge_lines.value.reduce((s, l) => s + Number(l.open_after || 0), 0))
// Differenz der Zahlung zum Soll der Posten, auf die sie gebucht wird (Plus = zu viel, Minus = zu wenig)
const diff = computed(() => {
    const paid = charge_lines.value.reduce((s, l) => s + Number(l.amount || 0), 0)
    const credit = lines.value.filter(l => !l.charge_id).reduce((s, l) => s + Number(l.amount || 0), 0)
    const open_all = charge_lines.value.reduce((s, l) => s + Number(l.open_before || 0), 0)
    return credit > 0.004 ? credit : paid - open_all
})
</script>

<style scoped>
.immo-money-plan__period { display: block; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-plan__extra td:first-child { color: var(--oserp-text-muted); }
.immo-money-plan__input { max-width: 120px; margin-left: auto; }
.immo-money-plan__diff { display: flex; align-items: center; gap: var(--oserp-gap-xs); margin: var(--oserp-gap-sm) 0 0; font-size: 0.875rem; }
.immo-money-plan__diff--warn { color: rgb(var(--v-theme-warning)); }
</style>
