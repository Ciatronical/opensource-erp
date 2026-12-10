<!-- src/features/immo/components/finance/ops-deadlines.vue -->
<!-- Fristenliste aus einer Auswertungsfunktion (Gewährleistung, Versicherung) mit Tabelle der Stammdaten darunter -->
<template>
    <div class="u4-stack">
        <section-card :title="title" :icon="icon">
            <div v-if="!items.length" class="u4-empty"><p>{{ t('immo.finance.ops.no_deadlines') }}</p></div>
            <ul v-else class="u4-card-list">
                <li v-for="(i, k) in items" :key="k" class="u4-card"><div class="u4-row"><span class="u4-card__title u4-grow">{{ i.name || i.title || i.label || i.type_code }}</span><span class="u4-small">{{ formatDate(i.due_on || i.ends_on || i.expires_on) }}</span></div><div class="u4-small u4-muted">{{ i.reason || i.state }}</div></li>
            </ul>
            <v-alert v-for="w in warnings" :key="w.code" type="warning" variant="tonal" density="compact">{{ w.text }}</v-alert>
        </section-card>
        <slot />
    </div>
</template>

<script setup>
import { onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { compact } from './finance-util.js'
import './finance.css'

const props = defineProps({ fn: { type: String, required: true }, title: { type: String, required: true }, icon: { type: String, default: 'mdi-timer-outline' }, building_id: { type: [Number, String], default: null } })
const { t } = useI18n()
const store = immoStore()
const items = ref([])
const warnings = ref([])
async function load() {
    try {
        const r = await store.immoCall(props.fn, compact({ building_id: props.building_id ? Number(props.building_id) : null }))
        items.value = r.items || []
        warnings.value = r.warnings || []
    } catch (e) { store.showError(e) }
}
watch(() => props.building_id, load)
onMounted(load)
</script>
