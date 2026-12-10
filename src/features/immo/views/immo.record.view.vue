<!-- src/features/immo/views/immo.record.view.vue -->
<!-- Generische Detailseite eines Datensatzes (Route immo-record). -->
<template>
    <immo-entity-detail
        :key="route.params.entity + ':' + route.params.id"
        :entity="String(route.params.entity)"
        :id="String(route.params.id)"
        :back_to="{ name: 'immo-entities', params: { entity: route.params.entity } }"
        @deleted="router.push({ name: 'immo-entities', params: { entity: route.params.entity } })"
    />
</template>

<script setup>
import { useRoute, useRouter } from 'vue-router'
import ImmoEntityDetail from '../components/immo-entity-detail.vue'

const route = useRoute()
const router = useRouter()
</script>
