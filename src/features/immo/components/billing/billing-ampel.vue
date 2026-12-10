<!-- src/features/immo/components/billing/billing-ampel.vue -->
<!-- Frist als Ampel mit Resttagen (§ 556 Abs. 3 BGB); ampel kommt aus der Datenbank (red, yellow, green, done) -->
<template>
    <v-chip :color="AMPEL_COLOR[ampel] || 'default'" variant="tonal" size="small" :prepend-icon="AMPEL_ICON[ampel]" class="immo-bill-ampel">
        <template v-if="ampel === 'done'">{{ t('immo.bill.ampel.done') }}</template>
        <template v-else-if="days_left === null || days_left === undefined">{{ t('immo.bill.ampel.no_deadline') }}</template>
        <template v-else-if="days_left < 0">{{ t('immo.bill.ampel.overdue', { n: -days_left }) }}</template>
        <template v-else-if="days_left === 0">{{ t('immo.bill.ampel.today') }}</template>
        <template v-else>{{ t('immo.bill.ampel.days', { n: days_left }) }}</template>
    </v-chip>
</template>

<script setup>
import { useI18n } from 'vue-i18n'
import { AMPEL_COLOR, AMPEL_ICON } from './billing.lib.js'

defineProps({ ampel: { type: String, default: 'green' }, days_left: { type: Number, default: null } })
const { t } = useI18n()
</script>
