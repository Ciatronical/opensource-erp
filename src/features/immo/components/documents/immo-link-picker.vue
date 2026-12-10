<!-- src/features/immo/components/documents/immo-link-picker.vue -->
<!--
    Bezüge wählen: ein Dokument oder Schreiben kann an beliebig viele Dinge gehängt werden
    (Haus, Einheit, Vertrag, Zähler, Darlehen …). Art wählen, Treffer suchen, hinzufügen.

    v-model: Liste { entity_type, entity_id, label }
    Props: label (Überschrift), only_types (Liste erlaubter Arten, leer = alle mit Dokumentenablage)
-->
<template>
    <div class="immo-lp">
        <div v-if="modelValue.length" class="immo-lp__chips">
            <v-chip v-for="(l, i) in modelValue" :key="l.entity_type + ':' + l.entity_id" closable size="small" variant="tonal" @click:close="remove(i)">
                <span class="immo-lp__type">{{ typeLabel(l.entity_type) }}</span>&nbsp;{{ l.label || ('#' + l.entity_id) }}
            </v-chip>
        </div>
        <p v-else-if="!hide_empty" class="immo-lp__empty">{{ t('immo.documents.link.none') }}</p>
        <div class="immo-lp__row">
            <v-select v-model="entity_type" :items="type_items" item-title="title" item-value="value" :label="t('immo.documents.link.type')" :loading="loading" class="immo-lp__type-select" />
            <v-autocomplete
                v-model="picked"
                v-model:search="search"
                :items="hits"
                item-title="label"
                item-value="key"
                return-object
                no-filter
                clearable
                :disabled="!entity_type"
                :label="t('immo.documents.link.search')"
                :loading="searching"
                :no-data-text="t('immo.documents.link.no_hits')"
                @update:model-value="add"
            />
        </div>
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { tableOfType, typeLabel } from '../../composables/useImmoRefs.js'
import { loadLinkTypes } from './documents.lib.js'

const props = defineProps({
    hide_empty: { type: Boolean, default: false },
    modelValue: { type: Array, default: () => [] },
    only_types: { type: Array, default: () => [] },
})
const emit = defineEmits(['update:modelValue'])
const { t } = useI18n()
const store = immoStore()

const types = ref([])
const loading = ref(false)
const entity_type = ref(null)
const search = ref('')
const picked = ref(null)
const hits = ref([])
const searching = ref(false)
let timer = null

const type_items = computed(() => types.value
    .filter(x => !props.only_types.length || props.only_types.includes(x.code))
    .map(x => ({ value: x.code, title: typeLabel(x.code) })))

onMounted(async () => {
    loading.value = true
    try { types.value = await loadLinkTypes() } catch { types.value = [] } finally { loading.value = false }
    if (!entity_type.value && type_items.value.length) entity_type.value = type_items.value[0].value
})

async function run() {
    const table = tableOfType(entity_type.value)
    if (!table) { hits.value = []; return }
    searching.value = true
    try {
        const res = await store.immoCall('entityLookup', { entity: table, search: search.value || '', q: search.value || '', limit: 20 })
        hits.value = res.items || []
    } catch { hits.value = [] } finally { searching.value = false }
}
watch(entity_type, () => { picked.value = null; search.value = ''; hits.value = []; run() })
watch(search, (v) => {
    if (picked.value && v === picked.value.label) return
    clearTimeout(timer)
    timer = setTimeout(run, 250)
})

function add(item) {
    if (!item) return
    const exists = props.modelValue.some(l => l.entity_type === entity_type.value && Number(l.entity_id) === Number(item.key))
    if (!exists) emit('update:modelValue', [...props.modelValue, { entity_type: entity_type.value, entity_id: Number(item.key), label: item.label }])
    picked.value = null
    search.value = ''
}
function remove(i) {
    emit('update:modelValue', props.modelValue.filter((_l, idx) => idx !== i))
}
</script>

<style scoped>
.immo-lp__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap-sm); }
.immo-lp__empty { color: var(--oserp-text-muted); margin: 0 0 var(--oserp-gap-sm); font-size: 0.9em; }
.immo-lp__row { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 2fr); gap: var(--oserp-gap-sm); }
.immo-lp__type { color: var(--oserp-text-muted); }
@media (max-width: 600px) { .immo-lp__row { grid-template-columns: minmax(0, 1fr); } }
</style>
