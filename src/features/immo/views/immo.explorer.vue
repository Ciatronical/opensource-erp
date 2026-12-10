<!-- src/features/immo/views/immo.explorer.vue -->
<!-- „Alle Daten“: Verzeichnis aller Tabellen nach Fachbereich mit Suche; Klick öffnet die generische Liste. -->
<template>
    <div>
        <page-header :title="t('immo.explorer.title')" :subtitle="t('immo.explorer.subtitle', { n: visible_count })" />
        <v-text-field v-model="filter" :label="t('immo.explorer.filter')" prepend-inner-icon="mdi-magnify" clearable class="immo-explorer__filter" />
        <div v-if="!groups.length" class="immo-explorer__empty">
            <v-icon size="large">mdi-database-off-outline</v-icon>
            <p>{{ t('immo.explorer.none') }}</p>
        </div>
        <section-card v-for="g in groups" :key="g.code" :title="g.title" :subtitle="String(g.items.length)" icon="mdi-folder-outline" class="immo-explorer__group">
            <div class="immo-explorer__chips">
                <v-chip v-for="e in g.tables" :key="e.entity" :to="{ name: 'immo-entities', params: { entity: e.entity } }" variant="tonal" size="small">{{ e.title }}</v-chip>
            </div>
            <details v-if="g.catalogs.length" class="immo-explorer__catalogs" :open="!!filter">
                <summary>{{ t('immo.explorer.catalogs', { n: g.catalogs.length }) }}</summary>
                <div class="immo-explorer__chips">
                    <v-chip v-for="e in g.catalogs" :key="e.entity" :to="{ name: 'immo-entities', params: { entity: e.entity } }" variant="outlined" size="small" prepend-icon="mdi-format-list-bulleted-type">{{ e.title }}</v-chip>
                </div>
            </details>
        </section-card>
    </div>
</template>

<script setup>
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../stores/immo.store.js'
import { entityLabel, areaLabel } from '../composables/useImmoFormat.js'

const { t } = useI18n()
const store = immoStore()
const filter = ref('')

const groups = computed(() => {
    const needle = (filter.value || '').toLowerCase()
    return store.areas.map(a => ({
        code: a.code,
        title: areaLabel(a.code, a.name),
        items: store.entities
            .filter(e => e.area === a.code && !e.is_child_hidden && e.access?.read !== false)
            .map(e => ({ ...e, title: entityLabel(e.entity, e.name) }))
            .filter(e => !needle || e.title.toLowerCase().includes(needle) || e.entity.includes(needle))
            .sort((x, y) => x.title.localeCompare(y.title)),
    })).filter(g => g.items.length).map(g => ({ ...g, tables: g.items.filter(e => !e.catalog), catalogs: g.items.filter(e => e.catalog) }))
})
const visible_count = computed(() => groups.value.reduce((n, g) => n + g.items.length, 0))
</script>

<style scoped>
.immo-explorer__filter { max-width: 420px; }
.immo-explorer__chips :deep(.v-chip) { max-width: 100%; height: auto; min-height: 24px; }
.immo-explorer__chips :deep(.v-chip__content) { white-space: normal; }
.immo-explorer__catalogs { margin-top: var(--oserp-gap); }
.immo-explorer__catalogs summary { cursor: pointer; color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap-sm); }
.immo-explorer__group { margin-bottom: var(--oserp-gap-lg); }
.immo-explorer__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); }
.immo-explorer__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); }
</style>
