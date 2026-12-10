<!-- src/features/immo/components/money/money-amount.vue -->
<!-- Betrag in der Landesschreibweise; mit signed werden Minusbeträge hervorgehoben (Rückstand, Verlust) -->
<template>
    <span class="immo-money-amount" :class="{ 'immo-money-amount--neg': signed && n < 0, 'immo-money-amount--pos': signed && n > 0 }">{{ text }}</span>
</template>

<script setup>
import { computed } from 'vue'
import { formatMoney } from '../../composables/useImmoFormat.js'

const props = defineProps({ value: { type: [Number, String], default: null }, signed: Boolean, dash: { type: Boolean, default: true } })
const n = computed(() => Number(props.value))
const text = computed(() => (props.value === null || props.value === '' || Number.isNaN(n.value) ? (props.dash ? '–' : '') : formatMoney(n.value)))
</script>

<style scoped>
.immo-money-amount { font-variant-numeric: tabular-nums; white-space: nowrap; }
.immo-money-amount--neg { color: rgb(var(--v-theme-error)); }
.immo-money-amount--pos { color: rgb(var(--v-theme-success)); }
</style>
