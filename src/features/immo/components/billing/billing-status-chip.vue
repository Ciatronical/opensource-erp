<!-- src/features/immo/components/billing/billing-status-chip.vue -->
<!-- Status der Abrechnung: Name aus dem Statuskatalog der Datenbank; Farbe nach den Kennzeichen des Katalogs (bearbeitbar, gesperrt, ersetzt) -->
<template>
    <v-chip v-if="code" size="small" variant="tonal" :color="color" :prepend-icon="icon">{{ catLabel('settlement_statuses_immo', code, name) }}</v-chip>
</template>

<script setup>
import { computed, onMounted } from 'vue'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { billingCatalogs, ensureBillingCatalogs } from './billing.lib.js'

const props = defineProps({ code: { type: String, default: '' }, name: { type: String, default: '' } })
const s = computed(() => billingCatalogs.statuses[props.code] || null)
const color = computed(() => (!s.value ? 'default' : s.value.is_active_version === false ? 'default' : s.value.allows_recalc ? 'warning' : 'primary'))
const icon = computed(() => (!s.value ? undefined : s.value.allows_recalc ? 'mdi-pencil-outline' : 'mdi-lock-outline'))
onMounted(ensureBillingCatalogs)
</script>
