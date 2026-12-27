<!-- src/features/immo/components/immo-attachment-tab.vue -->
<!--
    Reiter eines Datensatzes: Dokumente, Notizen, Fristen, Klärungspunkte, Verlauf.
    Ist die API-Funktion noch nicht gebaut (IMMO_FUNCTION_UNKNOWN / IMMO_NOT_IMPLEMENTED),
    erscheint ein erklärender Leerzustand statt eines Fehlers.

    Props: kind ('documents'|'notes'|'deadlines'|'clarifications'|'history'), entity_type, entity_id
-->
<template>
    <div class="immo-att">
        <immo-entity-list
            v-if="kind === 'deadlines'"
            entity="deadlines_immo"
            embedded
            :navigate="false"
            :base_filter="[{ column: 'entity_type', op: 'eq', value: entity_type }, { column: 'entity_id', op: 'eq', value: Number(entity_id) }]"
            :defaults="{ entity_type, entity_id: Number(entity_id) }"
        />
        <template v-else>
            <v-progress-linear v-if="loading" indeterminate />
            <div v-if="missing" class="immo-att__empty">
                <v-icon size="large">{{ icon }}</v-icon>
                <p>{{ t('immo.attachment.missing', { name: t(`immo.attachment.${kind}`) }) }}</p>
            </div>
            <v-alert v-else-if="error" type="error" variant="tonal" density="compact">
                {{ store.errorText(error) }}
                <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
            </v-alert>
            <template v-else-if="!loading">
                <div v-if="kind === 'documents' && store.entityInfo('documents_immo')" class="immo-att__bar">
                    <v-btn color="primary" variant="tonal" prepend-icon="mdi-upload" data-test="att-upload" @click="upload_open = true">{{ t('immo.upload.title') }}</v-btn>
                </div>
                <div v-if="kind === 'notes'" class="immo-att__new">
                    <v-textarea v-model="note_body" :label="t('immo.attachment.new_note')" rows="2" auto-grow />
                    <v-btn color="primary" variant="flat" :disabled="!note_body" :loading="saving" @click="addNote">{{ t('immo.save') }}</v-btn>
                </div>
                <div v-if="!items.length" class="immo-att__empty">
                    <v-icon size="large">{{ icon }}</v-icon>
                    <p>{{ t(`immo.attachment.empty_${kind}`) }}</p>
                </div>
                <v-list v-else lines="two" density="compact">
                    <v-list-item v-for="(it, i) in items" :key="it.id ?? i" :title="item_title(it)" :subtitle="item_subtitle(it)">
                        <template v-if="kind === 'documents'" #append>
                            <v-btn icon="mdi-download" size="small" variant="text" :aria-label="t('immo.attachment.download')" @click="download(it)" />
                        </template>
                    </v-list-item>
                </v-list>
            </template>
        </template>
        <immo-upload-dialog v-if="kind === 'documents'" v-model="upload_open" :link="{ entity_type, entity_id: Number(entity_id) }" @uploaded="load" />
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../stores/immo.store.js'
import { formatDateTime, formatDate, catalogLabel, fieldLabel } from '../composables/useImmoFormat.js'
import ImmoEntityList from './immo-entity-list.vue'
import ImmoUploadDialog from './immo-upload-dialog.vue'

const props = defineProps({
    kind: { type: String, required: true },
    entity_type: { type: String, required: true },
    entity_id: { type: [String, Number], required: true },
})
const { t } = useI18n()
const store = immoStore()

const items = ref([])
const loading = ref(false)
const error = ref(null)
const missing = ref(false)
const saving = ref(false)
const note_body = ref('')
const upload_open = ref(false)

const icon = computed(() => ({
    documents: 'mdi-file-document-outline', notes: 'mdi-note-text-outline', clarifications: 'mdi-help-circle-outline', history: 'mdi-history',
})[props.kind] || 'mdi-information-outline')

const SOURCES = {
    documents: { fn: 'immoDocumentsList', key: 'documents' },
    notes: { fn: 'immoNotesList', key: 'notes' },
    clarifications: { fn: 'immoClarificationsList', key: 'clarifications' },
    history: { fn: 'getAuditLog', key: 'entries' },
}

async function load() {
    if (props.kind === 'deadlines') return
    const src = SOURCES[props.kind]
    loading.value = true
    error.value = null
    missing.value = false
    try {
        const payload = props.kind === 'history'
            ? { entity_type: props.entity_type, record_id: Number(props.entity_id), limit: 100 }
            : { entity_type: props.entity_type, entity_id: Number(props.entity_id), filter: props.kind === 'clarifications' ? { entity_type: props.entity_type, entity_id: Number(props.entity_id) } : undefined }
        const res = await store.immoCall(src.fn, payload)
        items.value = res[src.key] || []
    } catch (e) {
        if (e.isMissing) missing.value = true
        else error.value = e
        items.value = []
    } finally {
        loading.value = false
    }
}

function item_title(it) {
    if (props.kind === 'history') return it.action_name || it.action_code
    return it.title || it.original_name || it.name || it.body || it.question || it.text || ('#' + it.id)
}
function item_subtitle(it) {
    if (props.kind === 'history') {
        const cols = Array.isArray(it.changed_columns) ? ' · ' + it.changed_columns.map(c => fieldLabel(it.table_name || `${props.entity_type}s_immo`, c, c.replace(/_(code|id)$/, '').split('_').map(w => w.charAt(0).toUpperCase() + w.slice(1)).join(' '))).join(', ') : ''
        return [formatDateTime(it.occurred_at), it.employee_name].filter(Boolean).join(' · ') + cols
    }
    const when = it.created_at ? formatDateTime(it.created_at) : (it.doc_date ? formatDate(it.doc_date) : '')
    const type = it.document_type_code ? catalogLabel('document_types_immo', it.document_type_code, it.document_type_name || it.document_type_code) : ''
    return [when, type].filter(Boolean).join(' · ')
}

async function addNote() {
    saving.value = true
    try {
        await store.immoCall('immoNotesSave', { entity_type: props.entity_type, entity_id: Number(props.entity_id), body: note_body.value }, { toast: true })
        note_body.value = ''
        await load()
    } catch { /* Meldung kam als Einblendung */ } finally {
        saving.value = false
    }
}

async function download(doc) {
    try {
        const res = await axios.post('/api/immo/', { action: 'immoDocumentDownload', document_id: doc.id, disposition: 'attachment' }, { responseType: 'blob' })
        const url = URL.createObjectURL(res.data)
        const a = document.createElement('a')
        a.href = url
        a.download = doc.original_name || doc.title || `document-${doc.id}`
        a.click()
        URL.revokeObjectURL(url)
    } catch {
        store.showError({ code: 'IMMO_FILE_MISSING' })
    }
}

watch(() => [props.kind, props.entity_type, props.entity_id], load, { immediate: true })
</script>

<style scoped>
.immo-att__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
.immo-att__bar { margin-bottom: var(--oserp-gap); }
.immo-att__new { display: flex; flex-direction: column; align-items: flex-start; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap); }
</style>
