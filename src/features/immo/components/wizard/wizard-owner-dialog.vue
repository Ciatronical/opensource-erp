<!-- src/features/immo/components/wizard/wizard-owner-dialog.vue -->
<!--
    Eigentümer direkt im Assistenten anlegen: Name, Art (Person, Unternehmen …), Kurzname, Verwaltungsart.
    Legt Person, Namen und Eigentümer mit EINEM Aufruf an (saveOwner) und meldet den neuen Eigentümer zurück.
    Auswahllisten kommen aus der Datenbank (ein immoBatch beim Öffnen).
    Props: modelValue. Events: update:modelValue, created({ key, label })
-->
<template>
    <v-dialog :model-value="modelValue" max-width="560" scrollable @update:model-value="$emit('update:modelValue', $event)">
        <v-card data-test="wz-owner-dialog">
            <v-card-title class="d-flex align-center">{{ t('immo.wizard.owner.new_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="$emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="wz-od__hint">{{ t('immo.wizard.owner.new_text') }}</p>
                <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mb-3">{{ store.errorText(error) }}</v-alert>
                <v-progress-linear v-if="loading" indeterminate />
                <v-row density="compact">
                    <v-col cols="12"><v-text-field v-model="f.name" :label="t('immo.wizard.owner.new_name') + ' *'" :error-messages="errors.name" :hint="t('immo.wizard.owner.new_name_hint')" persistent-hint autofocus data-test="wz-owner-name" /></v-col>
                    <v-col cols="12" sm="6"><v-select v-model="f.party_type_code" :items="party_types" :label="t('immo.wizard.owner.new_type') + ' *'" :error-messages="errors.party_type_code" data-test="wz-owner-type" /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="f.short_name" :label="t('immo.wizard.owner.new_short')" :placeholder="f.name" :hint="t('immo.wizard.owner.new_short_hint')" persistent-hint data-test="wz-owner-short" /></v-col>
                    <v-col cols="12"><v-select v-model="f.management_type_code" :items="management_types" :label="t('immo.wizard.owner.new_management')" clearable /></v-col>
                </v-row>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" :loading="saving" data-test="wz-owner-save" @click="save">{{ t('immo.wizard.owner.new_save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'

const props = defineProps({ modelValue: { type: Boolean, default: false } })
const emit = defineEmits(['update:modelValue', 'created'])
const { t } = useI18n()
const store = immoStore()
const loading = ref(false)
const saving = ref(false)
const error = ref(null)
const party_types = ref([])
const management_types = ref([])
const f = reactive({ name: '', party_type_code: null, short_name: '', management_type_code: null })
const errors = reactive({})

async function open() {
    Object.assign(f, { name: '', party_type_code: null, short_name: '', management_type_code: null })
    for (const k of Object.keys(errors)) delete errors[k]
    error.value = null
    if (party_types.value.length) return
    loading.value = true
    try {
        const look = (entity) => ({ fn: 'entityLookup', payload: { entity, q: '', limit: 50 } })
        const [pt, mt] = await store.immoBatch([look('party_types_immo'), look('management_types_immo')])
        party_types.value = (pt?.items || []).map(i => ({ value: i.key, title: i.label }))
        management_types.value = (mt?.items || []).map(i => ({ value: i.key, title: i.label }))
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => props.modelValue, v => { if (v) open() }, { immediate: true })

async function save() {
    for (const k of Object.keys(errors)) delete errors[k]
    const req = t('immo.wizard.err.required')
    if (!f.name.trim()) errors.name = req
    if (!f.party_type_code) errors.party_type_code = req
    if (Object.keys(errors).length) return
    saving.value = true; error.value = null
    try {
        const name = f.name.trim()
        const res = await store.immoCall('saveOwner', { name, party_kind: f.party_type_code, short_name: f.short_name.trim() || undefined, management_kind: f.management_type_code || undefined })
        const owner = { key: res.owner_id, label: f.short_name.trim() || name }
        emit('created', { key: owner.key, label: owner.label || name })
        emit('update:modelValue', false)
    } catch (e) {
        error.value = e
    } finally {
        saving.value = false
    }
}
</script>

<style scoped>
.wz-od__hint { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
</style>
