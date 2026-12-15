<!-- src/features/immo/components/documents/immo-letter-receive-dialog.vue -->
<!--
    Posteingang: ein eingehendes Schreiben (Brief, E-Mail, Telefonat, Vermerk) erfassen und zuordnen.
    Scan oder E-Mail-Datei kann angehängt werden; eine Antwortfrist legt automatisch eine Frist an.

    Props: modelValue, defaults { in_reply_to_id, entity_links[] }
    Events: update:modelValue, saved(Antwort mit communication_id)
-->
<template>
    <v-dialog :model-value="modelValue" max-width="640" scrollable :fullscreen="display.smAndDown.value" @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.documents.receive.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="immo-rc__hint">{{ t('immo.documents.receive.hint') }}</p>
                <v-row density="compact">
                    <v-col cols="12" sm="6"><v-select v-model="form.type_code" :items="type_items" item-title="title" item-value="value" :label="t('immo.documents.receive.type')" /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="form.occurred_at" type="datetime-local" :label="t('immo.documents.receive.received_at')" /></v-col>
                    <v-col cols="12"><v-text-field v-model="form.sender_name" :label="t('immo.documents.receive.sender')" /></v-col>
                    <v-col cols="12"><v-text-field v-model="form.subject" :label="t('immo.documents.letter.subject')" :error-messages="errors.subject" /></v-col>
                    <v-col cols="12"><v-textarea v-model="form.body_text" :label="t('immo.documents.receive.content')" rows="4" auto-grow /></v-col>
                    <v-col cols="12" sm="6"><v-file-input v-model="scan" :label="t('immo.documents.receive.scan')" prepend-icon="" prepend-inner-icon="mdi-paperclip" accept="application/pdf,image/*,text/plain" show-size /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="form.answer_due_on" type="date" :label="t('immo.documents.receive.answer_due')" :hint="t('immo.documents.receive.answer_hint')" persistent-hint /></v-col>
                    <v-col cols="12"><v-switch v-model="form.is_legally_relevant" :label="t('immo.documents.receive.legal')" hide-details color="primary" /></v-col>
                </v-row>
                <h4 class="immo-rc__h">{{ t('immo.documents.receive.assign') }}</h4>
                <immo-link-picker v-model="targets" :only_types="target_types" />
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" :loading="busy" :disabled="!form.subject && !form.body_text" data-test="receive-save" @click="save">{{ t('immo.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoLinkPicker from './immo-link-picker.vue'
import { uploadDocument } from './documents.lib.js'

const props = defineProps({ modelValue: Boolean, defaults: { type: Object, default: () => ({}) } })
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const target_types = ['contract', 'unit', 'building', 'party', 'settlement', 'rent_increase']
const types = ref([])
const targets = ref([])
const scan = ref(null)
const busy = ref(false)
const errors = reactive({})
const form = reactive({ type_code: 'letter', subject: '', body_text: '', sender_name: '', occurred_at: '', answer_due_on: '', is_legally_relevant: false })

const type_items = computed(() => types.value.map(x => ({ value: x.code, title: catLabel('communication_types_immo', x.code, x.name) })))

async function loadTypes() {
    if (types.value.length) return
    try {
        const res = await store.immoCall('entityList', { entity: 'communication_types_immo', limit: 50, columns: ['code', 'name', 'active'] })
        types.value = (res.rows || []).filter(r => r.values.active !== false).map(r => ({ code: r.key, name: r.label }))
    } catch { types.value = [] }
}

watch(() => props.modelValue, open => {
    if (!open) return
    loadTypes()
    Object.assign(form, { type_code: 'letter', subject: '', body_text: '', sender_name: '', occurred_at: '', answer_due_on: '', is_legally_relevant: false })
    scan.value = null
    targets.value = [...(props.defaults.entity_links || [])].filter(l => target_types.includes(l.entity_type)).map(l => ({ entity_type: l.entity_type, entity_id: l.entity_id, label: '' }))
})

async function save() {
    busy.value = true
    try {
        const payload = { type_code: form.type_code, subject: form.subject, body_text: form.body_text, is_legally_relevant: form.is_legally_relevant }
        if (form.sender_name) payload.sender_name = form.sender_name
        if (form.occurred_at) payload.occurred_at = new Date(form.occurred_at).toISOString()
        if (form.answer_due_on) payload.answer_due_on = form.answer_due_on
        if (props.defaults.in_reply_to_id) payload.in_reply_to_id = props.defaults.in_reply_to_id
        const entity = {}
        for (const l of targets.value) entity[`${l.entity_type}_id`] = l.entity_id
        if (Object.keys(entity).length) payload.entity = entity
        const file = Array.isArray(scan.value) ? scan.value[0] : scan.value
        if (file) {
            const up = await uploadDocument(file, { document_type_code: 'correspondence', title: form.subject || file.name, links: targets.value.map(l => ({ entity_type: l.entity_type, entity_id: l.entity_id })) })
            payload.document_id = up.document_id
        }
        const res = await store.immoCall('immoCommunicationReceive', payload)
        toast.success(t('immo.documents.receive.saved'))
        emit('saved', res)
        emit('update:modelValue', false)
    } catch (e) {
        Object.assign(errors, store.fieldErrors(e))
        store.showError(e)
    } finally { busy.value = false }
}
</script>

<style scoped>
.immo-rc__hint { color: var(--oserp-text-muted); font-size: 0.9em; }
.immo-rc__h { margin: var(--oserp-gap) 0 var(--oserp-gap-xs); font-size: 0.95em; }
</style>
