<!-- src/features/immo/components/immo-field.vue -->
<!--
    Ein Feld nach Spaltenart der Metadaten (kind): Text, Langtext, Zahl, Geld, Prozent,
    Datum, Zeitpunkt, Uhrzeit, Ja/Nein, Katalog-Auswahl, Verweis mit Suche, Liste, jsonb.

    Props: column (Spalte aus metaEntity), entity (Tabelle), modelValue, label_text (Klartext
           des Verweises, für die Anzeige vor der Suche), error (Text), disabled
    Events: update:modelValue
-->
<template>
    <v-switch
        v-if="column.kind === 'boolean'"
        :model-value="!!modelValue"
        :label="label"
        :disabled="disabled"
        :error-messages="error"
        color="primary"
        @update:model-value="emit('update:modelValue', !!$event)"
    />
    <v-textarea
        v-else-if="column.kind === 'longtext'"
        :model-value="modelValue"
        :label="label"
        :hint="help"
        :disabled="disabled"
        :error-messages="error"
        rows="3"
        auto-grow
        @update:model-value="emit('update:modelValue', $event === '' ? null : $event)"
    />
    <immo-json-editor
        v-else-if="column.kind === 'json'"
        :model-value="modelValue"
        :label="label"
        :disabled="disabled"
        :error="error"
        @update:model-value="emit('update:modelValue', $event)"
    />
    <v-combobox
        v-else-if="column.kind === 'list'"
        :model-value="modelValue || []"
        :label="label"
        :hint="help"
        :disabled="disabled"
        :error-messages="error"
        multiple
        chips
        closable-chips
        @update:model-value="emit('update:modelValue', $event?.length ? $event : null)"
    />
    <v-autocomplete
        v-else-if="column.kind === 'choice' && catalog_table && !lookup_choice"
        :model-value="modelValue"
        :items="choice_items"
        item-title="title"
        item-value="value"
        :label="label"
        :hint="help"
        :disabled="disabled"
        :error-messages="error"
        :clearable="!column.required"
        @update:model-value="emit('update:modelValue', $event ?? null)"
    />
    <v-autocomplete
        v-else-if="(column.kind === 'reference' && column.ref) || (column.kind === 'choice' && lookup_choice)"
        :model-value="modelValue"
        :items="lookup_items"
        item-title="label"
        item-value="key"
        :label="label"
        :hint="help"
        :disabled="disabled"
        :error-messages="error"
        :loading="lookup_loading"
        :clearable="!column.required"
        no-filter
        @update:search="onSearch"
        @update:model-value="emit('update:modelValue', $event ?? null)"
        @focus="onFocus"
    >
        <template #no-data>
            <v-list-item :title="t('immo.lookup.none')" />
        </template>
    </v-autocomplete>
    <v-text-field
        v-else
        :model-value="modelValue"
        :label="label"
        :hint="help"
        :type="input_type"
        :step="input_step"
        :suffix="suffix"
        :disabled="disabled"
        :error-messages="error"
        persistent-hint
        @update:model-value="onInput"
    />
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../stores/immo.store.js'
import { fieldLabel, fieldHelp, catalogLabel } from '../composables/useImmoFormat.js'
import ImmoJsonEditor from './immo-json-editor.vue'

const props = defineProps({
    column: { type: Object, required: true },
    entity: { type: String, required: true },
    modelValue: { default: null },
    label_text: { type: String, default: '' },
    error: { type: String, default: '' },
    disabled: Boolean,
    extra_options: { type: Array, default: () => [] },
})
const emit = defineEmits(['update:modelValue'])
const { t } = useI18n()
const store = immoStore()

const label_base = computed(() => fieldLabel(props.entity, props.column.name, props.column.label))
const label = computed(() => (props.column.required ? label_base.value + ' *' : label_base.value))
const help = computed(() => fieldHelp(props.entity, props.column.name, label_base.value, props.column.help))

const catalog_table = computed(() => props.column.ref?.type === 'catalog' ? props.column.ref.entity : null)
// Große Kataloge liefert metaEntity nicht als Liste, sondern als Suche (lookup)
const catalog_meta = computed(() => store.meta_cache[props.entity]?.options?.[catalog_table.value])
const lookup_choice = computed(() => !!catalog_meta.value?.lookup)
const choice_items = computed(() => {
    const table = catalog_table.value
    const options = props.extra_options.length ? props.extra_options
        : (catalog_meta.value?.options || store.catalogOptions(table))
    const list = options.filter(o => o.active !== false || o.value === props.modelValue)
    return list.map(o => ({ value: o.value, title: catalogLabel(table, o.value, o.label) }))
})

const input_type = computed(() => ({
    integer: 'number', number: 'number', money: 'number', percent: 'number',
    date: 'date', datetime: 'datetime-local', time: 'time',
})[props.column.kind] || 'text')
const input_step = computed(() => props.column.kind === 'integer' ? 1 : (['money'].includes(props.column.kind) ? 0.01 : 'any'))
const suffix = computed(() => props.column.kind === 'money' ? '€' : (props.column.kind === 'percent' ? '%' : ''))

function onInput(v) {
    if (v === '' || v === null || v === undefined) return emit('update:modelValue', null)
    if (['integer', 'number', 'money', 'percent'].includes(props.column.kind)) return emit('update:modelValue', Number(v))
    emit('update:modelValue', v)
}

// ───────── Verweis mit Suche ─────────
const lookup_items = ref([])
const lookup_loading = ref(false)
let timer = null
let loaded_initial = false

function seed() {
    if (props.modelValue !== null && props.modelValue !== undefined && !lookup_items.value.some(i => i.key === props.modelValue)) {
        lookup_items.value = [{ key: props.modelValue, label: props.label_text || ('#' + props.modelValue) }, ...lookup_items.value]
    }
}
watch(() => [props.modelValue, props.label_text], seed, { immediate: true })

async function runLookup(q) {
    lookup_loading.value = true
    try {
        const res = await store.immoCall('entityLookup', { entity: props.column.ref.entity, search: q || '', q: q || '', limit: 20 })
        const items = res.items || []
        const current = lookup_items.value.find(i => i.key === props.modelValue)
        lookup_items.value = current && !items.some(i => i.key === current.key) ? [current, ...items] : items
    } catch {
        // Suche nicht verfügbar: Auswahl bleibt bei den vorhandenen Einträgen
    } finally {
        lookup_loading.value = false
    }
}
function onFocus() {
    if (!loaded_initial) { loaded_initial = true; runLookup('') }
}
function onSearch(q) {
    clearTimeout(timer)
    const current = lookup_items.value.find(i => i.key === props.modelValue)
    if (current && q === current.label) return
    timer = setTimeout(() => runLookup(q), 250)
}
</script>
