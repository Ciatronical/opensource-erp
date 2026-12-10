<!-- src/features/immo/components/immo-ref-link.vue -->
<!--
    Verweis auf einen Datensatz (Entitätstyp + Nummer) als Link mit Klartext.
    Props: entity_type, entity_id, plain (nur Text ohne Link), label (Label vom Server, unverändert)
-->
<template>
    <component :is="route && !plain ? 'router-link' : 'span'" v-if="entity_type && entity_id" :to="route || undefined" class="immo-ref" @click.stop>
        <span class="immo-ref__type">{{ typeLabel(entity_type) }}</span>
        <span class="immo-ref__name">{{ text }}</span>
    </component>
</template>

<script setup>
import { computed, onMounted, watch } from 'vue'
import { loadEntityTypes, refLabel, refRoute, requestRefLabel, typeLabel } from '../composables/useImmoRefs.js'

const props = defineProps({
    entity_type: { type: String, default: '' },
    entity_id: { type: [Number, String], default: null },
    plain: { type: Boolean, default: false },
    label: { type: String, default: '' },   // vom Server geliefertes Label: wird unverändert angezeigt
})

const route = computed(() => refRoute(props.entity_type, props.entity_id))
const text = computed(() => props.label || refLabel(props.entity_type, props.entity_id) || ('#' + props.entity_id))

async function ensure() {
    try { await loadEntityTypes() } catch { return }
    requestRefLabel(props.entity_type, props.entity_id)
}
onMounted(ensure)
watch(() => [props.entity_type, props.entity_id], ensure)
</script>

<style scoped>
.immo-ref { display: inline-flex; gap: var(--oserp-gap-xs); align-items: baseline; color: var(--oserp-primary); text-decoration: none; }
a.immo-ref:hover .immo-ref__name { text-decoration: underline; }
.immo-ref__type { color: var(--oserp-text-muted); font-size: 0.85em; }
</style>
