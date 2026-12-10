<!-- src/features/immo/components/billing/billing-owner-gate.vue -->
<!--
    Zeigt den Inhalt nur, wenn ein Eigentümer gewählt ist; sonst eine Auswahl "Für wen rechnen Sie ab?".
    Hat der Benutzer genau einen Eigentümer, wird er sofort gewählt.
-->
<template>
    <slot v-if="store.owner_id" />
    <section-card v-else :title="t('immo.bill.gate.title')" icon="mdi-account-circle-outline">
        <p class="immo-bill-gate__text">{{ t('immo.bill.gate.text') }}</p>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="!owners.length" type="info" variant="tonal">{{ t('immo.bill.gate.none') }}</v-alert>
        <div v-else class="immo-bill-gate__list">
            <v-btn v-for="o in owners" :key="o.key" variant="tonal" prepend-icon="mdi-account-outline" class="immo-bill-touch" @click="store.setOwner(o.key)">{{ o.label }}</v-btn>
        </div>
    </section-card>
</template>

<script setup>
import { onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'

const { t } = useI18n()
const store = immoStore()
const owners = ref([])
const loading = ref(false)

async function loadOwners() {
    loading.value = true
    try { owners.value = (await store.immoCall('entityLookup', { entity: 'owners_immo', q: '', limit: 50 })).items || [] } catch { owners.value = [] } finally { loading.value = false }
}
onMounted(() => { if (!store.owner_id) loadOwners() })
watch(owners, (list) => { if (!store.owner_id && list.length === 1) store.setOwner(list[0].key) })
</script>

<style scoped>
.immo-bill-gate__text { margin: 0 0 var(--oserp-gap); color: var(--oserp-text-muted); }
.immo-bill-gate__list { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
.immo-bill-touch { min-height: 44px; }
</style>
