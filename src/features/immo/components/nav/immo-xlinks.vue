<!-- src/features/immo/components/nav/immo-xlinks.vue -->
<!--
    Querverbindungen: aus einer Akte (Eigentümer, Grundstück, Haus, Einheit, Person) mit einem Klick in die Nachbarbereiche.
    Props: kind (owner | plot | building | unit | party), entity_id. Zeigt nur Ziele, die es gibt und für die der Benutzer das Recht hat.
-->
<template>
    <nav class="immo-xlinks" :aria-label="t('immo.xlinks.label')">
        <span class="immo-xlinks__label">{{ t('immo.xlinks.label') }}</span>
        <v-btn v-for="l in links" :key="l.key" size="small" variant="tonal" :prepend-icon="l.icon" :to="l.to" :data-immo-xlink="l.key">{{ t(`immo.xlinks.${l.key}`) }}</v-btn>
    </nav>
</template>

<script setup>
import { computed } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'

const props = defineProps({ kind: { type: String, required: true }, entity_id: { type: [Number, String], required: true } })
const { t } = useI18n()
const router = useRouter()
const id = computed(() => String(props.entity_id))

// Abfolge je Akte: Zähler, Verträge, Geld, Dokumente, Post, Vorgänge – nur was zur Ebene passt
const defs = computed(() => {
    const ref = { entity_type: props.kind, entity_id: id.value }
    const all = {
        meters: { icon: 'mdi-counter', to: { name: 'immo-meters', query: props.kind === 'building' ? { building: id.value } : {} } },
        contracts: { icon: 'mdi-file-sign', to: { name: 'immo-contracts' } },
        new_contract: { icon: 'mdi-file-plus-outline', to: { name: 'immo-contract-new' } },
        accounts: { icon: 'mdi-book-account-outline', to: { name: 'immo-money-accounts' } },
        documents: { icon: 'mdi-file-document-multiple-outline', to: { name: 'immo-documents', query: { tab: 'file', ...ref } } },
        letters: { icon: 'mdi-email-multiple-outline', to: { name: 'immo-letters', query: ref } },
        new_letter: { icon: 'mdi-email-edit-outline', to: { name: 'immo-letter-new', query: ref } },
        processes: { icon: 'mdi-sitemap-outline', to: { name: 'immo-processes' } },
        billing: { icon: 'mdi-calculator-variant-outline', to: { name: 'immo-billing' } },
        finance: { icon: 'mdi-bank-outline', to: { name: 'immo-finance' } },
        operations: { icon: 'mdi-wrench-clock', to: { name: 'immo-operations' } },
    }
    const per = {
        owner: ['contracts', 'accounts', 'finance', 'documents', 'letters', 'new_letter', 'processes'],
        plot: ['meters', 'contracts', 'documents', 'processes', 'billing'],
        building: ['meters', 'contracts', 'new_contract', 'accounts', 'billing', 'operations', 'documents', 'new_letter', 'processes'],
        unit: ['meters', 'contracts', 'new_contract', 'documents', 'new_letter', 'processes'],
        party: ['contracts', 'accounts', 'letters', 'new_letter', 'documents'],
    }
    return (per[props.kind] || []).map(k => ({ key: k, ...all[k] }))
})
const links = computed(() => defs.value.filter(l => router.hasRoute(l.to.name)))
</script>

<style scoped>
.immo-xlinks { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap); }
.immo-xlinks__label { color: var(--oserp-text-muted); font-size: 0.9em; margin-right: var(--oserp-gap-xs); }
</style>
