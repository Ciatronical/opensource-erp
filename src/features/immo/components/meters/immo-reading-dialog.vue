<!-- src/features/immo/components/meters/immo-reading-dialog.vue -->
<!--
    Einzelne Ablesung erfassen: Register, Datum, Stand, Ableseweise; zeigt Vorwert und Verbrauch sofort und danach die
    Befunde der Plausibilität (verändern oder verhindern die Ablesung nie).

    Props: modelValue, point { id, name, unit_code }, on (Vorgabedatum, JJJJ-MM-TT)
    Events: update:modelValue, saved
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="560" @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.meters.read.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="mr__point">{{ point?.name }}<span v-if="device"> · {{ t('immo.meters.node.serial', { no: device.serial_no || '–' }) }}</span></p>
                <v-progress-linear v-if="loading" indeterminate />
                <template v-else-if="!saved">
                    <v-select v-if="registers.length > 1" v-model="register_id" :items="register_items" :label="t('immo.meters.read.register')" />
                    <v-text-field v-model="reading_date" type="date" :label="t('immo.meters.read.date')" :error-messages="errors.reading_date" />
                    <v-text-field
                        v-model="value_text" inputmode="decimal" :label="t('immo.meters.read.value')" :suffix="unit_symbol" :error-messages="errors.value" autofocus
                        :hint="previous ? t('immo.meters.read.previous', { value: formatNumber(previous.value, 4), unit: unit_symbol, date: formatDate(previous.date) }) : t('immo.meters.read.no_previous')" persistent-hint
                        @keyup.enter="save"
                    />
                    <p v-if="consumption_text" class="mr__live" :class="{ 'mr__live--bad': is_falling }">{{ consumption_text }}</p>
                    <v-select v-model="mode" :items="mode_items" :label="t('immo.meters.read.mode')" />
                    <v-text-field v-model="note" :label="t('immo.meters.read.note')" />
                </template>
                <template v-else>
                    <v-alert type="success" variant="tonal" density="compact">{{ t('immo.meters.read.saved') }}</v-alert>
                    <ul v-if="saved.findings?.length" class="mr__findings">
                        <li v-for="f in saved.findings" :key="f.id" :class="`mr__finding--${f.severity_code}`">
                            <v-icon :icon="SEVERITY[f.severity_code]?.icon || 'mdi-information-outline'" :color="SEVERITY[f.severity_code]?.color" size="small" /> {{ f.message }}
                        </li>
                    </ul>
                    <p v-else class="mr__ok"><v-icon icon="mdi-check-circle-outline" color="success" size="small" /> {{ t('immo.meters.read.plausible') }}</p>
                </template>
                <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-2">{{ store.errorText(error) }}</v-alert>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <template v-if="!saved">
                    <v-btn variant="text" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="saving" :disabled="loading" @click="save">{{ t('immo.save') }}</v-btn>
                </template>
                <v-btn v-else color="primary" variant="flat" @click="emit('update:modelValue', false)">{{ t('immo.close') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'
import { isoDate, parseNumber, READ_MODES, readMode, SEVERITY, unitSymbol } from './useMeters.js'

const props = defineProps({ modelValue: Boolean, point: { type: Object, default: null }, on: { type: String, default: '' } })
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const loading = ref(false)
const saving = ref(false)
const saved = ref(null)
const error = ref(null)
const errors = ref({})
const device = ref(null)
const registers = ref([])
const previous = ref(null)
const register_id = ref(null)
const reading_date = ref(isoDate())
const value_text = ref('')
const mode = ref('manual')
const note = ref('')

const mode_items = computed(() => READ_MODES.map(m => ({ value: m.key, title: t(`immo.meters.mode.${m.key}`) })))
const register_items = computed(() => registers.value.map(r => ({ value: r.id, title: r.label || catTitle(r) })))
const catTitle = (r) => r.register_type_code
const unit_symbol = computed(() => unitSymbol(registers.value.find(r => r.id === register_id.value)?.unit_code || props.point?.unit_code))
const value = computed(() => parseNumber(value_text.value))
const is_falling = computed(() => value.value !== null && previous.value && value.value < Number(previous.value.value))
const consumption_text = computed(() => {
    if (value.value === null || !previous.value) return ''
    const diff = value.value - Number(previous.value.value)
    return is_falling.value ? t('immo.meters.read.falling') : t('immo.meters.read.diff', { value: formatNumber(diff, 4), unit: unit_symbol.value })
})

async function load() {
    saved.value = null; error.value = null; errors.value = {}; value_text.value = ''; note.value = ''; mode.value = 'manual'
    reading_date.value = isoDate()
    if (!props.point) return
    loading.value = true
    try {
        const res = await store.immoCall('getMeterTree', { meter_point_id: props.point.id, on: reading_date.value })
        const node = res.tree?.[0]
        device.value = node?.device || null
        registers.value = node?.device?.registers || []
        register_id.value = registers.value.find(r => r.is_primary)?.id || registers.value[0]?.id || null
        previous.value = node?.last_reading || null
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => [props.modelValue, props.point?.id], ([open]) => { if (open) load() })

async function save() {
    errors.value = {}; error.value = null
    if (value.value === null) { errors.value = { value: t('immo.error.IMMO_REQUIRED') }; return }
    saving.value = true
    try {
        const m = readMode(mode.value)
        const res = await store.immoCall('saveReading', {
            ...(register_id.value ? { register_id: register_id.value } : { meter_point_id: props.point.id }),
            reading_date: reading_date.value, value: value.value, reading_kind_code: m.reading_kind_code, source_code: m.source_code, note: note.value || undefined,
        })
        saved.value = res
        emit('saved')
    } catch (e) {
        errors.value = store.fieldErrors(e)
        if (!Object.keys(errors.value).length) error.value = e
    } finally {
        saving.value = false
    }
}
</script>

<style scoped>
.mr__point { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
.mr__live { margin: var(--oserp-gap-xs) 0 var(--oserp-gap); font-weight: var(--oserp-section-title-weight); }
.mr__live--bad { color: rgb(var(--v-theme-error)); }
.mr__findings { list-style: none; padding: 0; margin: var(--oserp-gap) 0 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.mr__ok { margin-top: var(--oserp-gap); }
</style>
