<!-- src/features/immo/components/immo-json-editor.vue -->
<!--
    Strukturierter Editor für jsonb-Felder: flache Objekte als Schlüssel-Wert-Zeilen,
    alles andere (Listen, Verschachteltes) als Text mit Prüfung. Umschaltbar.
-->
<template>
    <div class="immo-json">
        <div class="immo-json__head">
            <span class="immo-json__label">{{ label }}</span>
            <v-spacer />
            <v-btn-toggle v-model="mode" density="compact" mandatory variant="outlined" divided>
                <v-btn value="rows" size="x-small" :disabled="!flat">{{ t('immo.json.rows') }}</v-btn>
                <v-btn value="text" size="x-small">{{ t('immo.json.text') }}</v-btn>
            </v-btn-toggle>
        </div>
        <template v-if="mode === 'rows'">
            <div v-for="(row, i) in rows" :key="i" class="immo-json__row">
                <v-text-field v-model="row.key" :label="t('immo.json.key')" :disabled="disabled" @update:model-value="emitRows" />
                <v-text-field v-model="row.value" :label="t('immo.json.value')" :disabled="disabled" @update:model-value="emitRows" />
                <v-btn icon="mdi-close" size="small" variant="text" :disabled="disabled" :aria-label="t('immo.remove')" @click="removeRow(i)" />
            </div>
            <v-btn size="small" variant="text" prepend-icon="mdi-plus" :disabled="disabled" @click="addRow">{{ t('immo.json.add') }}</v-btn>
        </template>
        <v-textarea
            v-else
            v-model="text"
            rows="4"
            auto-grow
            class="immo-json__text"
            :disabled="disabled"
            :error-messages="parse_error || error"
            @update:model-value="emitText"
        />
        <div v-if="error && mode === 'rows'" class="immo-json__error">{{ error }}</div>
    </div>
</template>

<script setup>
import { ref, watch, computed } from 'vue'
import { useI18n } from 'vue-i18n'

const props = defineProps({
    modelValue: { default: null },
    label: { type: String, default: '' },
    disabled: Boolean,
    error: { type: String, default: '' },
})
const emit = defineEmits(['update:modelValue'])
const { t } = useI18n()

const isFlat = v => v && typeof v === 'object' && !Array.isArray(v) && Object.values(v).every(x => x === null || ['string', 'number', 'boolean'].includes(typeof x))
const flat = computed(() => props.modelValue === null || props.modelValue === undefined || isFlat(props.modelValue))

const mode = ref(flat.value ? 'rows' : 'text')
const rows = ref([])
const text = ref('')
const parse_error = ref('')
let internal = false

function load(v) {
    rows.value = isFlat(v) ? Object.entries(v).map(([key, value]) => ({ key, value: value === null ? '' : String(value) })) : []
    text.value = v === null || v === undefined ? '' : JSON.stringify(v, null, 2)
}
load(props.modelValue)
watch(() => props.modelValue, v => {
    if (internal) { internal = false; return }
    load(v)
    if (!flat.value) mode.value = 'text'
})

function emitRows() {
    const obj = {}
    for (const r of rows.value) if (r.key) obj[r.key] = r.value
    internal = true
    emit('update:modelValue', Object.keys(obj).length ? obj : null)
}
function emitText() {
    parse_error.value = ''
    if (!text.value.trim()) { internal = true; emit('update:modelValue', null); return }
    try {
        internal = true
        emit('update:modelValue', JSON.parse(text.value))
    } catch {
        parse_error.value = t('immo.json.invalid')
    }
}
function addRow() { rows.value.push({ key: '', value: '' }) }
function removeRow(i) { rows.value.splice(i, 1); emitRows() }
watch(mode, m => { if (m === 'rows') load(props.modelValue) })
</script>

<style scoped>
.immo-json { border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius-sm); padding: var(--oserp-gap-sm); }
.immo-json__head { display: flex; align-items: center; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap-sm); }
.immo-json__label { color: var(--oserp-text-muted); font-size: 0.875rem; }
.immo-json__row { display: grid; grid-template-columns: 1fr 2fr auto; gap: var(--oserp-gap-sm); align-items: center; }
.immo-json__text :deep(textarea) { font-family: monospace; }
.immo-json__error { color: rgb(var(--v-theme-error)); font-size: 0.75rem; }
</style>
