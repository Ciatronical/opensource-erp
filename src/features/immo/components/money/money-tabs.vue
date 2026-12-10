<!-- src/features/immo/components/money/money-tabs.vue -->
<!--
    Unterreiter des Bereichs "Geld": Gewinn, Bank-Eingang, Sollstellung, Mietkonten, Mahnwesen,
    Vorschau und Kontrolle, Eigentümerabrechnung, Periodenabschluss. Jede Ansicht bindet ihn unter dem Seitenkopf ein.
-->
<template>
    <!-- Unterpunkte stehen jetzt im Modulrahmen (immo.layout.vue, Gruppe "Geld"); die Zeile hier bleibt aus, damit nichts doppelt erscheint -->
    <nav v-if="show_inner" class="immo-money-tabs" :aria-label="t('immo.money.nav_label')">
        <v-tabs :model-value="current" show-arrows density="compact" color="primary" @update:model-value="go">
            <v-tab v-for="tab in tabs" :key="tab.name" :value="tab.name" :prepend-icon="tab.icon">
                {{ t(`immo.money.tab.${tab.key}`) }}
                <v-badge v-if="tab.count" inline color="warning" :content="tab.count" />
            </v-tab>
        </v-tabs>
    </nav>
</template>

<script setup>
import { computed } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'

const props = defineProps({
    // Zähler je Reiter, z. B. { bank: 4 }
    counts: { type: Object, default: () => ({}) },
})
const { t } = useI18n()
const show_inner = false
const route = useRoute()
const router = useRouter()

const base = [
    { key: 'profit', name: 'immo-money', icon: 'mdi-chart-waterfall' },
    { key: 'bank', name: 'immo-money-bank', icon: 'mdi-bank-transfer-in' },
    { key: 'charges', name: 'immo-money-charges', icon: 'mdi-calendar-month-outline' },
    { key: 'accounts', name: 'immo-money-accounts', icon: 'mdi-book-account-outline' },
    { key: 'dunning', name: 'immo-money-dunning', icon: 'mdi-email-alert-outline' },
    { key: 'outlook', name: 'immo-money-outlook', icon: 'mdi-chart-timeline-variant' },
    { key: 'owner', name: 'immo-money-owner', icon: 'mdi-account-cash-outline' },
    { key: 'close', name: 'immo-money-close', icon: 'mdi-lock-clock' },
]
const tabs = computed(() => base.map(b => ({ ...b, count: props.counts[b.key] || 0 })))
// das Mietkonto eines Vertrags gehört zum Reiter Mietkonten
const current = computed(() => (route.name === 'immo-money-account' ? 'immo-money-accounts' : route.name))
function go(name) { if (name && name !== route.name) router.push({ name }) }
</script>

<style scoped>
.immo-money-tabs { margin-bottom: var(--oserp-gap-lg); border-bottom: 1px solid var(--oserp-border); }
</style>
