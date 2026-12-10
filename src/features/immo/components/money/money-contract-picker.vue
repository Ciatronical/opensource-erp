<!-- src/features/immo/components/money/money-contract-picker.vue -->
<!-- Vertragssuche mit Treffern vom Server (Vertragsnummer, Titel); modelValue = Vertrags-Nummer (id) -->
<template>
    <v-autocomplete
        :model-value="modelValue"
        :items="items"
        item-title="label"
        item-value="key"
        :label="label || t('immo.money.contract')"
        :loading="loading"
        :no-data-text="t('immo.money.picker.none')"
        no-filter
        :menu-props="{ maxHeight: 320, maxWidth: 640 }"
        clearable
        autocomplete="off"
        @update:search="onSearch"
        @update:model-value="$emit('update:modelValue', $event)"
        @focus="onSearch('')"
    />
</template>

<script setup>
import { ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'

const props = defineProps({ modelValue: { type: [Number, String], default: null }, label: { type: String, default: '' }, initial: { type: Array, default: () => [] } })
defineEmits(['update:modelValue'])
const { t } = useI18n()
const store = immoStore()
const items = ref([...props.initial])
const loading = ref(false)
let timer = null
let last = null

function onSearch(q) {
    const text = (q || '').trim()
    if (text === last) return
    last = text
    clearTimeout(timer)
    timer = setTimeout(async () => {
        loading.value = true
        try {
            const res = await store.immoCall('entityLookup', { entity: 'contracts_immo', q: text, limit: 20 })
            const found = res.items || []
            const keep = items.value.filter(i => i.key === props.modelValue && !found.some(f => f.key === i.key))
            items.value = [...keep, ...found]
        } catch { /* Liste bleibt */ } finally {
            loading.value = false
        }
    }, 250)
}
watch(() => props.initial, (v) => { if (v?.length && !items.value.length) items.value = [...v] })
</script>
