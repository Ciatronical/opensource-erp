<!-- src/features/immo/components/contracts/contracts-lookup.vue -->
<!--
    Suchfeld für einen Datensatz einer Tabelle (Person, Einheit, Haus, Eigentümer …) über entityLookup.
    Props: modelValue (Schlüssel), entity, label, filter (optional), error, clearable
    Event: update:modelValue, picked(item)
-->
<template>
    <v-autocomplete
        :model-value="modelValue"
        :items="items"
        item-title="label"
        item-value="key"
        :label="label"
        :loading="loading"
        :error-messages="error"
        :clearable="clearable"
        :no-data-text="t('immo.contracts.lookup_empty')"
        no-filter
        @update:search="onSearch"
        @update:model-value="onPick"
    />
</template>

<script setup>
import { onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'

const props = defineProps({
    modelValue: { type: [Number, String], default: null },
    entity: { type: String, required: true },
    label: { type: String, default: '' },
    error: { type: String, default: '' },
    clearable: { type: Boolean, default: false },
})
const emit = defineEmits(['update:modelValue', 'picked'])
const { t } = useI18n()
const store = immoStore()
const items = ref([])
const loading = ref(false)
let timer = null

async function load(q) {
    loading.value = true
    try {
        const res = await store.immoCall('entityLookup', { entity: props.entity, q: q || '', search: q || '', limit: 20 })
        const list = res.items || []
        const cur = items.value.find(i => i.key === props.modelValue)
        items.value = cur && !list.some(i => i.key === cur.key) ? [cur, ...list] : list
    } catch { /* Suche nicht verfügbar */ } finally { loading.value = false }
}
async function loadCurrent() {
    if (!props.modelValue || items.value.some(i => i.key === props.modelValue)) return
    try {
        const res = await store.immoCall('entityLookup', { entity: props.entity, ids: [props.modelValue] })
        items.value = [...(res.items || []), ...items.value]
    } catch { /* ignorieren */ }
}
function onSearch(q) {
    clearTimeout(timer)
    if (q && items.value.some(i => i.label === q)) return
    timer = setTimeout(() => load(q), 250)
}
function onPick(v) {
    emit('update:modelValue', v)
    emit('picked', items.value.find(i => i.key === v) || null)
}
onMounted(async () => { await load(''); await loadCurrent() })
watch(() => props.modelValue, loadCurrent)
</script>
