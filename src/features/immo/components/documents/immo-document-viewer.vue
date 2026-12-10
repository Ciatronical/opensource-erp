<!-- src/features/immo/components/documents/immo-document-viewer.vue -->
<!--
    Dokumentvorschau: PDF und Bild direkt, Text als Text, alles andere als Download.
    Die Datei kommt über den Download-Endpunkt (immoDocumentDownload, mit Rechteprüfung und Zugriffsprotokoll).

    Props: document { id, mime_type, original_name, title }, page (Seite, zu der ein PDF springt)
-->
<template>
    <div class="immo-viewer">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="warning" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="url || text !== null">
            <iframe v-if="kind === 'pdf'" :key="frame_key" :src="pdf_src" class="immo-viewer__frame" :title="document.title || document.original_name" />
            <img v-else-if="kind === 'image'" :src="url" class="immo-viewer__img" :alt="document.title || document.original_name">
            <pre v-else-if="kind === 'text'" class="immo-viewer__text">{{ text }}</pre>
        </template>
        <div v-if="kind === 'other' && !loading" class="immo-viewer__other">
            <v-icon size="x-large">mdi-file-outline</v-icon>
            <p>{{ t('immo.documents.viewer.no_preview') }}</p>
        </div>
        <div class="immo-viewer__bar">
            <v-btn size="small" variant="text" prepend-icon="mdi-download" @click="download">{{ t('immo.attachment.download') }}</v-btn>
            <v-btn v-if="url && kind !== 'text'" size="small" variant="text" prepend-icon="mdi-open-in-new" :href="url" target="_blank" rel="noopener">{{ t('immo.documents.viewer.new_tab') }}</v-btn>
        </div>
    </div>
</template>

<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { fetchDocumentBlob, isImage, isPdf, isText, saveDocumentFile } from './documents.lib.js'

const props = defineProps({ document: { type: Object, required: true }, page: { type: Number, default: 0 } })
const { t } = useI18n()
const store = immoStore()

const url = ref('')
const text = ref(null)
const loading = ref(false)
const error = ref(null)
const frame_key = ref(0)

const kind = computed(() => isPdf(props.document.mime_type) ? 'pdf' : isImage(props.document.mime_type) ? 'image' : isText(props.document.mime_type) ? 'text' : 'other')
const pdf_src = computed(() => url.value + (props.page ? `#page=${props.page}` : ''))

function release() { if (url.value) URL.revokeObjectURL(url.value); url.value = ''; text.value = null }

async function load() {
    release()
    error.value = null
    if (kind.value === 'other') return
    loading.value = true
    try {
        const blob = await fetchDocumentBlob(props.document.id, 'inline')
        if (kind.value === 'text') text.value = (await blob.text()).slice(0, 20000)
        else url.value = URL.createObjectURL(blob)
    } catch (e) {
        error.value = { code: e?.response?.status === 404 ? 'IMMO_FILE_MISSING' : 'IMMO_NETWORK', message: '' }
    } finally { loading.value = false }
}

async function download() {
    try { await saveDocumentFile(props.document) } catch { store.showError({ code: 'IMMO_FILE_MISSING' }) }
}

watch(() => props.document.id, load, { immediate: true })
watch(() => props.page, () => { frame_key.value++ })
onBeforeUnmount(release)
</script>

<style scoped>
.immo-viewer__frame { width: 100%; height: min(70vh, 640px); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius-sm); background: var(--oserp-surface); }
.immo-viewer__img { max-width: 100%; max-height: 70vh; display: block; margin: 0 auto; border-radius: var(--oserp-radius-sm); }
.immo-viewer__text { white-space: pre-wrap; max-height: 60vh; overflow: auto; padding: var(--oserp-gap-sm); background: var(--oserp-surface-soft); border-radius: var(--oserp-radius-sm); }
.immo-viewer__other { text-align: center; padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); }
.immo-viewer__bar { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-top: var(--oserp-gap-xs); }
</style>
