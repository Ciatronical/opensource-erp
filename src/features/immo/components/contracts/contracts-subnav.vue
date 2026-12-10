<!-- src/features/immo/components/contracts/contracts-subnav.vue -->
<!-- Untermenü des Bereichs Verträge: Verträge, Mieterhöhungen, Kautionen. -->
<template>
    <!-- Unterpunkte stehen jetzt im Modulrahmen (Gruppe "Mieter & Verträge") -->
    <v-tabs v-if="show_inner" :model-value="current" class="immo-csub" density="comfortable" show-arrows>
        <v-tab v-for="x in tabs" :key="x.name" :value="x.name" :to="{ name: x.name }" :prepend-icon="x.icon">{{ t(x.title) }}</v-tab>
    </v-tabs>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'

defineProps({ current: { type: String, default: 'immo-contracts' } })
const { t } = useI18n()
const show_inner = false
const tabs = computed(() => [
    { name: 'immo-contracts', title: 'immo.contracts.sub.contracts', icon: 'mdi-file-sign' },
    { name: 'immo-rent-increases', title: 'immo.contracts.sub.increases', icon: 'mdi-trending-up' },
    { name: 'immo-deposits', title: 'immo.contracts.sub.deposits', icon: 'mdi-safe-square-outline' },
])
</script>

<style scoped>
.immo-csub { margin-bottom: var(--oserp-gap-lg); border-bottom: 1px solid var(--oserp-border-soft); }
</style>
