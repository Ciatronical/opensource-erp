<!-- src/features/immo/views/processes/immo.processes.vue -->
<!--
    Vorgänge: „Heute zu tun“, laufende Vorgänge (Filter, Fortschritt) und „Vorgang starten“ (Katalog der Vorlagen).
    Reiter über ?tab=today|running|start.
-->
<template>
    <div>
        <page-header :title="t('immo.process.title')" :subtitle="t('immo.process.subtitle')" />
        <v-tabs :model-value="tab" density="comfortable" class="immo-procs__tabs" @update:model-value="set_tab">
            <v-tab value="today" prepend-icon="mdi-calendar-check-outline">{{ t('immo.process.tab.today') }}</v-tab>
            <v-tab value="running" prepend-icon="mdi-sitemap-outline">{{ t('immo.process.tab.running') }}</v-tab>
            <v-tab value="start" prepend-icon="mdi-play-circle-outline">{{ t('immo.process.tab.start') }}</v-tab>
        </v-tabs>
        <section-card v-if="tab === 'today'" :title="t('immo.process.tab.today')" icon="mdi-calendar-check-outline"><immo-process-today /></section-card>
        <section-card v-else-if="tab === 'running'" :title="t('immo.process.tab.running')" icon="mdi-sitemap-outline"><immo-process-list /></section-card>
        <section-card v-else :title="t('immo.process.tab.start')" icon="mdi-play-circle-outline"><immo-process-start /></section-card>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import ImmoProcessToday from '../../components/processes/immo-process-today.vue'
import ImmoProcessList from '../../components/processes/immo-process-list.vue'
import ImmoProcessStart from '../../components/processes/immo-process-start.vue'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const tab = computed(() => (['today', 'running', 'start'].includes(route.query.tab) ? route.query.tab : 'today'))
const set_tab = v => router.replace({ query: { ...route.query, tab: v } })
</script>

<style scoped>
.immo-procs__tabs { margin-bottom: var(--oserp-gap-lg); }
</style>
