<!-- src/features/immo/components/billing/billing-tenant-lines.vue -->
<!--
    Rechenweg einer Mieterzeile: je Kostenart Schlüssel, Gesamtmenge, Anteil, Zeitanteil und Betrag (settlement_lines_immo über getSettlement).
    Heizkosten nach HeizkostenV (Grund- und Verbrauchskosten, Kürzung) und CO2-Aufteilung stehen als eigene Blöcke. Props: tenant (Mieterzeile)
-->
<template>
    <div class="immo-bill-lines">
        <div v-if="!groups.length" class="immo-bill-step__sub">{{ t('immo.bill.lines.none') }}</div>
        <div v-for="g in groups" :key="g.code" class="immo-bill-lines__group" :class="{ 'immo-bill-lines__group--heat': g.heating }">
            <div class="immo-bill-lines__head">
                <strong>{{ g.label }}</strong>
                <v-chip v-if="g.heating" size="x-small" variant="tonal" color="info" prepend-icon="mdi-radiator">{{ t('immo.bill.lines.heating') }}</v-chip>
                <span class="immo-bill-lines__sum">{{ formatMoney(g.sum) }}</span>
            </div>
            <ul class="immo-bill-lines__list">
                <li v-for="l in g.lines" :key="l.id">
                    <div class="immo-bill-lines__main">
                        <span v-if="l.part_role_code && l.part_role_code !== 'general'" class="immo-bill-lines__role">{{ catLabel('part_roles_immo', l.part_role_code, l.part_role_code) }}</span>
                        <span>{{ l.key_label }}</span>
                        <span class="immo-bill-lines__amt">{{ formatMoney(l.amount) }}</span>
                    </div>
                    <div class="immo-bill-step__sub">
                        <template v-if="l.basis_amount !== null && l.key_total">{{ t('immo.bill.lines.formula', { basis: formatMoney(l.basis_amount), value: formatNumber(l.key_value, 2), total: formatNumber(l.key_total, 2), unit: unitText(l.key_unit_code) }) }}</template>
                        <template v-if="l.time_denominator && l.time_numerator !== l.time_denominator"> · {{ t('immo.bill.lines.time', { n: l.time_numerator, total: l.time_denominator }) }}</template>
                        <template v-if="l.is_estimated"> · {{ t('immo.bill.lines.estimated') }}<template v-if="l.estimate_note">: {{ l.estimate_note }}</template></template>
                    </div>
                    <div v-if="l.explanation" class="immo-bill-lines__why">{{ l.explanation }}</div>
                </li>
            </ul>
        </div>
        <div v-if="tenant.cut_pct" class="immo-bill-lines__note">
            <v-icon size="small" color="warning">mdi-content-cut</v-icon>
            {{ t('immo.bill.lines.cut', { pct: formatNumber(tenant.cut_pct, 1), amount: formatMoney(tenant.cut_amount) }) }}
        </div>
        <div v-if="tenant.co2_tenant_amount !== null && tenant.co2_tenant_amount !== undefined" class="immo-bill-lines__note">
            <v-icon size="small" color="info">mdi-molecule-co2</v-icon>
            {{ t('immo.bill.lines.co2', { tenant: formatMoney(tenant.co2_tenant_amount), landlord: formatMoney(tenant.co2_landlord_amount || 0) }) }}
        </div>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { useSettlementWork } from './useSettlementWork.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import './billing-step.css'

const props = defineProps({ tenant: { type: Object, required: true } })
const { t } = useI18n()
const work = useSettlementWork()
const unitText = (u) => (u ? catLabel('measure_units_immo', u, u) : '')

const HEAT_ROLES = ['heating_base', 'heating_consumption', 'hot_water_base', 'hot_water_consumption']
const groups = computed(() => {
    const map = new Map()
    work.lines.value.filter(l => l.settlement_tenant_id === props.tenant.id).forEach((l) => {
        if (!map.has(l.cost_type_code)) map.set(l.cost_type_code, { code: l.cost_type_code, label: l.cost_type_label || catLabel('cost_types_immo', l.cost_type_code, l.cost_type_code), sum: 0, lines: [], heating: false })
        const g = map.get(l.cost_type_code)
        g.sum += Number(l.amount || 0)
        g.lines.push(l)
        if (HEAT_ROLES.includes(l.part_role_code)) g.heating = true
    })
    return [...map.values()]
})
</script>

<style scoped>
.immo-bill-lines { padding: var(--oserp-gap); display: flex; flex-direction: column; gap: var(--oserp-gap); }
.immo-bill-lines__group { border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); background: var(--oserp-surface); padding: var(--oserp-gap-sm) var(--oserp-gap); }
.immo-bill-lines__head { display: flex; align-items: center; gap: var(--oserp-gap-sm); flex-wrap: wrap; }
.immo-bill-lines__sum { margin-left: auto; font-weight: 600; font-variant-numeric: tabular-nums; }
.immo-bill-lines__list { margin: var(--oserp-gap-xs) 0 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.immo-bill-lines__main { display: flex; gap: var(--oserp-gap-sm); flex-wrap: wrap; align-items: baseline; }
.immo-bill-lines__role { font-size: 0.75rem; padding: 0 var(--oserp-gap-sm); border-radius: 999px; background: var(--oserp-primary-soft); }
.immo-bill-lines__amt { margin-left: auto; font-variant-numeric: tabular-nums; }
.immo-bill-lines__why { font-size: 0.8125rem; color: var(--oserp-text-muted); font-style: italic; overflow-wrap: anywhere; }
.immo-bill-lines__note { display: flex; gap: var(--oserp-gap-sm); align-items: center; font-size: 0.875rem; }
</style>
