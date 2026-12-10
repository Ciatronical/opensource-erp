<!-- src/features/immo/views/immo.entity-list.view.vue -->
<!-- Generische Liste einer Tabelle (Route immo-entities). ?new=1 öffnet gleich das Formular. -->
<template>
    <div>
        <page-header :title="title" :subtitle="description" :back-to="{ name: 'immo-entities-overview' }" :back-label="t('immo.back')" />
        <v-alert v-if="unknown" type="warning" variant="tonal">{{ t('immo.explorer.unknown_entity') }}</v-alert>
        <section-card v-else plain>
            <immo-entity-list :key="entity" :entity="entity" embedded class="pa-3" />
        </section-card>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useRoute } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../stores/immo.store.js'
import { entityLabel, untech } from '../composables/useImmoFormat.js'
import ImmoEntityList from '../components/immo-entity-list.vue'

const { t } = useI18n()
const route = useRoute()
const store = immoStore()
const entity = computed(() => String(route.params.entity))
const info = computed(() => store.entityInfo(entity.value))
const unknown = computed(() => !info.value)
const title = computed(() => entityLabel(entity.value, info.value?.name))
const description = computed(() => untech(store.meta_cache[entity.value]?.meta?.description || ''))
</script>
