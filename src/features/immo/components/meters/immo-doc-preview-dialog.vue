<!-- src/features/immo/components/meters/immo-doc-preview-dialog.vue -->
<!--
    Vorschau eines Belegs (Bild, PDF, Text) mit Download. Die Datei kommt über immoDocumentDownload (inline); der Server
    liefert nur Bilder, PDF und Text inline aus, alles andere nur als Download.

    Props: modelValue, doc { id, title, original_name, mime_type }
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="960" @update:model-value="emit('update:modelValue', $event)">
        <v-card class="dp">
            <v-card-title class="dp__title">
                <span class="dp__name">{{ doc?.title || doc?.original_name || ('#' + doc?.id) }}</span>
                <v-spacer />
                <v-btn icon="mdi-download" variant="text" size="small" :aria-label="t('immo.attachment.download')" @click="saveDocument(doc)" />
                <v-btn icon="mdi-close" variant="text" size="small" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" />
            </v-card-title>
            <v-card-text class="dp__body">
                <v-progress-linear v-if="loading" indeterminate />
                <v-alert v-else-if="failed" type="warning" variant="tonal" density="compact">{{ t('immo.meters.docs.no_preview') }}</v-alert>
                <img v-else-if="kind === 'image'" :src="url" :alt="doc?.title || ''" class="dp__img" />
                <object v-else-if="kind === 'pdf'" :data="url" type="application/pdf" class="dp__pdf"><a :href="url" target="_blank" rel="noopener">{{ t('immo.meters.docs.open_pdf') }}</a></object>
                <pre v-else-if="kind === 'text'" class="dp__text">{{ text }}</pre>
            </v-card-text>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { onBeforeUnmount, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { fetchDocumentBlob, previewKind, saveDocument } from './useMeters.js'

const props = defineProps({ modelValue: Boolean, doc: { type: Object, default: null } })
const emit = defineEmits(['update:modelValue'])
const { t } = useI18n()
const display = useDisplay()

const loading = ref(false)
const failed = ref(false)
const kind = ref(null)
const url = ref('')
const text = ref('')

function reset() {
    if (url.value) URL.revokeObjectURL(url.value)
    url.value = ''; text.value = ''; kind.value = null; failed.value = false
}
async function load() {
    reset()
    if (!props.doc) return
    loading.value = true
    try {
        const blob = await fetchDocumentBlob(props.doc.id, 'inline')
        kind.value = previewKind(blob.type || props.doc.mime_type)
        if (!kind.value) failed.value = true
        else if (kind.value === 'text') text.value = await blob.text()
        else url.value = URL.createObjectURL(blob)
    } catch {
        failed.value = true
    } finally {
        loading.value = false
    }
}
watch(() => [props.modelValue, props.doc?.id], ([open]) => { if (open) load(); else reset() })
onBeforeUnmount(reset)
</script>

<style scoped>
.dp__title { display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.dp__name { overflow-wrap: anywhere; font-size: var(--oserp-section-title-size); }
.dp__body { min-height: 12rem; }
.dp__img { max-width: 100%; max-height: 75vh; display: block; margin: 0 auto; }
.dp__pdf { width: 100%; height: 75vh; }
.dp__text { white-space: pre-wrap; overflow-wrap: anywhere; }
</style>
