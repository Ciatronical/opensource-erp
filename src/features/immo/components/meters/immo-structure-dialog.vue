<!-- src/features/immo/components/meters/immo-structure-dialog.vue -->
<!--
    Strukturänderung am Zählerbaum: Zählerwechsel (changeMeterSwap) und Unterzähler hinzufügen (changeSubmeter).
    Erst Vorschau (dry_run, nichts wird gespeichert), dann Ausführen. Fehlt die Funktion in der Datenbank, steht ein Hinweis
    statt eines Fehlers und der Anwender kann stattdessen die Messstelle im Formular bearbeiten.

    Props: modelValue, kind ('swap'|'submeter'), point (bei swap die Messstelle, bei submeter die Rest-Messstelle), building_id, on
    Events: update:modelValue, saved
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="600" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t(`immo.meters.structure.title_${kind}`) }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="ms__point">{{ point?.name }}</p>
                <p class="ms__help">{{ t(`immo.meters.structure.help_${kind}`) }}</p>
                <v-alert v-if="missing" type="info" variant="tonal" density="compact">{{ t('immo.meters.structure.missing') }}</v-alert>
                <template v-else-if="!result?.applied">
                    <v-text-field v-model="effective_date" type="date" :label="t('immo.meters.structure.date')" :hint="t('immo.meters.structure.date_hint')" persistent-hint :error-messages="errors.effective_date" />
                    <template v-if="kind === 'swap'">
                        <v-text-field v-model="end_value" inputmode="decimal" :label="t('immo.meters.structure.old_end')" :suffix="unit" :error-messages="errors.old_end_reading" />
                        <v-text-field v-model="serial_no" :label="t('immo.meters.structure.new_serial')" :error-messages="errors.serial_no" />
                        <v-text-field v-model="start_value" inputmode="decimal" :label="t('immo.meters.structure.new_start')" :suffix="unit" />
                    </template>
                    <template v-else>
                        <v-autocomplete v-model="unit_id" :items="unit_items" item-title="title" item-value="value" :label="t('immo.meters.structure.unit')" :error-messages="errors.unit_id" />
                        <v-text-field v-model="key" :label="t('immo.meters.structure.key')" :hint="t('immo.meters.structure.key_hint')" persistent-hint :error-messages="errors.key" />
                        <v-text-field v-model="serial_no" :label="t('immo.meters.structure.new_serial')" />
                        <v-text-field v-model="start_value" inputmode="decimal" :label="t('immo.meters.structure.new_start')" />
                    </template>
                </template>
                <template v-if="result">
                    <v-alert :type="result.applied ? 'success' : 'info'" variant="tonal" density="compact" class="mt-2">{{ t(result.applied ? 'immo.meters.structure.done' : 'immo.meters.structure.preview') }}</v-alert>
                    <ul v-if="notes.length" class="ms__notes">
                        <li v-for="(n, i) in notes" :key="i"><v-icon :icon="n.icon" size="small" /> {{ n.text }}</li>
                    </ul>
                </template>
                <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-2">{{ store.errorText(error) }}</v-alert>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="emit('update:modelValue', false)">{{ result?.applied ? t('immo.close') : t('immo.cancel') }}</v-btn>
                <template v-if="!missing && !result?.applied">
                    <v-btn variant="tonal" :loading="busy === 'dry'" @click="run(true)">{{ t('immo.meters.structure.check') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy === 'real'" :disabled="!result" @click="run(false)">{{ t('immo.meters.structure.apply') }}</v-btn>
                </template>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { addDays, isoDate, parseNumber, unitSymbol } from './useMeters.js'

const props = defineProps({
    modelValue: Boolean, kind: { type: String, required: true }, point: { type: Object, default: null },
    building_id: { type: [Number, String], default: null }, on: { type: String, default: '' },
})
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const effective_date = ref(isoDate())
const end_value = ref('')
const start_value = ref('')
const serial_no = ref('')
const unit_id = ref(null)
const key = ref('')
const unit_items = ref([])
const result = ref(null)
const missing = ref(false)
const error = ref(null)
const errors = ref({})
const busy = ref('')
const unit = computed(() => unitSymbol(props.point?.unit_code))

const notes = computed(() => {
    const r = result.value
    if (!r) return []
    const text = (x) => (typeof x === 'string' ? x : x?.message || x?.text || x?.title || x?.code || '')
    return [
        ...(r.warnings || []).map(x => ({ icon: 'mdi-alert-outline', text: text(x) })),
        ...(r.tasks || []).map(x => ({ icon: 'mdi-clipboard-check-outline', text: text(x) })),
    ].filter(n => n.text)
})

function payload(dry_run) {
    const base = { effective_date: effective_date.value, dry_run, building_id: props.building_id ? Number(props.building_id) : undefined }
    if (props.kind === 'swap') {
        return { ...base, meter_point_id: props.point.id,
            old_end_reading: { value: parseNumber(end_value.value), date: addDays(effective_date.value, -1) },
            new_device: { serial_no: serial_no.value, ...(parseNumber(start_value.value) !== null ? { initial_reading: { value: parseNumber(start_value.value) } } : {}) } }
    }
    return { ...base, residual_point_id: props.point.id, unit_id: unit_id.value, key: key.value,
        ...(serial_no.value ? { serial_no: serial_no.value } : {}), ...(parseNumber(start_value.value) !== null ? { initial_reading: { value: parseNumber(start_value.value) } } : {}) }
}

async function run(dry) {
    errors.value = {}; error.value = null
    busy.value = dry ? 'dry' : 'real'
    try {
        const fn = props.kind === 'swap' ? 'changeMeterSwap' : 'changeSubmeter'
        result.value = await store.immoCall(fn, payload(dry))
        if (!dry) emit('saved')
    } catch (e) {
        if (e.isMissing) missing.value = true
        else { errors.value = store.fieldErrors(e); if (!Object.keys(errors.value).length) error.value = e }
    } finally {
        busy.value = ''
    }
}

async function loadUnits() {
    if (props.kind !== 'submeter' || !props.building_id) return
    try {
        const res = await store.immoCall('entityList', { entity: 'units_immo', limit: 200, columns: ['name'], filter: [{ column: 'building_id', op: 'eq', value: Number(props.building_id) }] })
        unit_items.value = (res.rows || []).map(r => ({ value: r.key, title: r.label }))
    } catch { unit_items.value = [] }
}

watch(() => props.modelValue, open => {
    if (!open) return
    result.value = null; error.value = null; errors.value = {}; missing.value = false
    effective_date.value = props.on || isoDate(); end_value.value = ''; start_value.value = ''; serial_no.value = ''; unit_id.value = null; key.value = ''
    loadUnits()
})
</script>

<style scoped>
.ms__point { font-weight: var(--oserp-section-title-weight); }
.ms__help { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
.ms__notes { list-style: none; padding: 0; margin: var(--oserp-gap) 0 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
</style>
