<!-- src/features/immo/components/meters/immo-meter-upload-dialog.vue -->
<!--
    Beleg am Zähler hochladen: wird automatisch mit der Messstelle (oder dem gewählten Gerät) verknüpft.

    Props: modelValue, point_id, devices [{ id, serial_no }], document_type_code (Vorgabe)
    Events: update:modelValue, uploaded({ document_id, duplicate })
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="560" @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.meters.docs.upload_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <v-file-input v-model="file" :label="t('immo.upload.file')" prepend-icon="" prepend-inner-icon="mdi-paperclip" accept="application/pdf,image/*,text/plain" show-size :error-messages="errors.file" data-test="meter-doc-file" />
                <v-select v-model="document_type_code" :items="type_items" :label="t('immo.upload.type')" :error-messages="errors.document_type_code" />
                <v-select v-model="target" :items="target_items" :label="t('immo.meters.docs.belongs_to')" />
                <v-text-field v-model="title" :label="t('immo.upload.name')" />
                <v-text-field v-model="doc_date" type="date" :label="t('immo.upload.doc_date')" />
                <v-alert v-if="duplicate" type="info" variant="tonal" density="compact">{{ t('immo.upload.duplicate') }}</v-alert>
                <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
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
import { computed, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { catItems } from '../../composables/useImmoCatalog.js'
import { LINK_DEVICE, LINK_POINT, uploadMeterDocument } from './useMeters.js'

const PREFERRED = ['utility_invoice', 'calibration_certificate', 'meter_photo', 'maintenance_contract', 'utility_contract', 'price_adjustment_notice', 'photo']
const props = defineProps({
    modelValue: Boolean, point_id: { type: [Number, String], required: true },
    devices: { type: Array, default: () => [] }, document_type_code: { type: String, default: 'utility_invoice' },
})
const emit = defineEmits(['update:modelValue', 'uploaded'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const file = ref(null)
const title = ref('')
const doc_date = ref('')
const document_type_code = ref(props.document_type_code)
const target = ref('point')
const busy = ref(false)
const duplicate = ref(false)
const error = ref(null)
const errors = ref({})

const type_items = computed(() => {
    const all = catItems('document_types_immo')
    return [...all.filter(i => PREFERRED.includes(i.value)).sort((a, b) => PREFERRED.indexOf(a.value) - PREFERRED.indexOf(b.value)), ...all.filter(i => !PREFERRED.includes(i.value))]
})
const target_items = computed(() => [
    { value: 'point', title: t('immo.meters.docs.to_point') },
    ...props.devices.map(d => ({ value: 'device:' + d.id, title: t('immo.meters.docs.to_device', { no: d.serial_no || '#' + d.id }) })),
])

watch(() => props.modelValue, open => {
    if (open) { file.value = null; title.value = ''; doc_date.value = ''; duplicate.value = false; error.value = null; errors.value = {}; target.value = 'point'; document_type_code.value = props.document_type_code }
})

async function upload() {
    const f = Array.isArray(file.value) ? file.value[0] : file.value
    if (!f) { errors.value = { file: t('immo.error.IMMO_REQUIRED') }; return }
    busy.value = true; error.value = null; errors.value = {}
    try {
        const link = target.value === 'point' ? { entity_type: LINK_POINT, entity_id: Number(props.point_id) } : { entity_type: LINK_DEVICE, entity_id: Number(target.value.split(':')[1]) }
        const payload = { links: [link] }
        if (document_type_code.value) payload.document_type_code = document_type_code.value
        if (title.value) payload.title = title.value
        if (doc_date.value) payload.doc_date = doc_date.value
        const out = await uploadMeterDocument(f, payload)
        duplicate.value = !!out.duplicate
        toast.success(t(out.duplicate ? 'immo.upload.duplicate' : 'immo.upload.done'))
        emit('uploaded', out)
        emit('update:modelValue', false)
    } catch (e) {
        errors.value = store.fieldErrors(e)
        if (!Object.keys(errors.value).length) error.value = e
    } finally {
        busy.value = false
    }
}
</script>
