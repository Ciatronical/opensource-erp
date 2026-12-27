<!-- src/features/immo/components/immo-upload-dialog.vue -->
<!--
    Beleg hochladen (immoDocumentUpload, multipart). Dokumente entstehen nur über den Upload,
    nicht über das generische Formular.

    Props: modelValue (offen), link { entity_type, entity_id } optional (Verknüpfung beim Hochladen)
    Events: update:modelValue, uploaded({ document_id, duplicate })
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="560" @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.upload.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <v-file-input v-model="file" :label="t('immo.upload.file')" prepend-icon="" prepend-inner-icon="mdi-paperclip" accept="application/pdf,image/*,text/plain" show-size :error-messages="errors.file" capture="environment" />
                <v-autocomplete v-model="document_type_code" :items="types" item-title="title" item-value="value" :label="t('immo.upload.type')" clearable :loading="types_loading" />
                <v-text-field v-model="title" :label="t('immo.upload.name')" />
                <v-text-field v-model="doc_date" type="date" :label="t('immo.upload.doc_date')" />
                <v-alert v-if="duplicate" type="info" variant="tonal" density="compact">{{ t('immo.upload.duplicate') }}</v-alert>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" :loading="busy" :disabled="!file" @click="upload">{{ t('immo.upload.start') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { reactive, ref, watch } from 'vue'
import axios from 'axios'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore, ImmoError } from '../stores/immo.store.js'
import { catalogLabel } from '../composables/useImmoFormat.js'

// preset_type: vorbelegte Dokumentart (z. B. 'photo' für das Foto eines Hauses)
const props = defineProps({ modelValue: Boolean, link: { type: Object, default: null }, preset_type: { type: String, default: null } })
const emit = defineEmits(['update:modelValue', 'uploaded'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const file = ref(null)
const title = ref('')
const doc_date = ref('')
const document_type_code = ref(null)
const types = ref([])
const types_loading = ref(false)
const busy = ref(false)
const duplicate = ref(false)
const errors = reactive({})

async function loadTypes() {
    if (types.value.length) return
    types_loading.value = true
    try {
        const res = await store.immoCall('entityList', { entity: 'document_types_immo', limit: 200, columns: ['code', 'name', 'active'] })
        types.value = (res.rows || []).filter(r => r.values.active !== false).map(r => ({ value: r.key, title: catalogLabel('document_types_immo', r.key, r.label) }))
    } catch { /* Auswahl bleibt leer, Typ ist optional */ } finally {
        types_loading.value = false
    }
}
watch(() => props.modelValue, open => {
    if (open) { file.value = null; title.value = ''; doc_date.value = ''; duplicate.value = false; if (props.preset_type) document_type_code.value = props.preset_type; loadTypes() }
})

async function upload() {
    const f = Array.isArray(file.value) ? file.value[0] : file.value
    if (!f) { errors.file = t('immo.error.IMMO_REQUIRED'); return }
    busy.value = true
    delete errors.file
    try {
        const payload = {}
        if (document_type_code.value) payload.document_type_code = document_type_code.value
        if (title.value) payload.title = title.value
        if (doc_date.value) payload.doc_date = doc_date.value
        if (props.link) payload.links = [props.link]
        const form = new FormData()
        form.append('action', 'immoDocumentUpload')
        form.append('file', f)
        form.append('payload', JSON.stringify(payload))
        const res = await axios.post('/api/immo/', form)
        if (!res.data?.success) throw new ImmoError(res.data?.text || 'IMMO_INTERNAL', res.data?.payload?.message, res.data?.payload?.params)
        const out = res.data.payload?.results || {}
        duplicate.value = !!out.duplicate
        toast.success(t(out.duplicate ? 'immo.upload.duplicate' : 'immo.upload.done'))
        emit('uploaded', out)
        emit('update:modelValue', false)
    } catch (e) {
        store.showError(e instanceof ImmoError ? e : new ImmoError(e?.response?.data?.text || 'IMMO_NETWORK', e?.response?.data?.payload?.message))
    } finally {
        busy.value = false
    }
}
</script>
