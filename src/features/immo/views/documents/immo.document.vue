<!-- src/features/immo/views/documents/immo.document.vue -->
<!--
    Ein Dokument: links die Vorschau (PDF, Bild), rechts Angaben, Bezüge und die KI-Auslesung mit der
    Vorschlags-Prüfung. Ohne KI-Freigabe bleibt alles von Hand nutzbar (Angaben, Bezüge, Ablage).
-->
<template>
    <div class="immo-doc">
        <page-header :title="doc ? (doc.title || doc.original_name || ('#' + doc.id)) : t('immo.documents.doc.title')" :subtitle="subtitle" :back-to="{ name: 'immo-documents' }">
            <immo-document-flow v-if="doc" :document_status="doc.status_code" :extraction_status="latest_extraction?.status_code || ''" />
            <template #actions>
                <v-btn v-if="doc && store.can('document.write')" variant="text" size="small" prepend-icon="mdi-delete-outline" @click="delete_open = true">{{ t('immo.delete') }}</v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="loading && !doc" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <v-row v-else-if="doc" class="immo-doc__cols">
            <v-col cols="12" md="6" class="immo-doc__left">
                <section-card :title="t('immo.documents.doc.preview')" icon="mdi-file-eye-outline">
                    <immo-document-viewer :document="doc" :page="page" />
                </section-card>
            </v-col>
            <v-col cols="12" md="6">
                <section-card :title="t('immo.documents.doc.data')" icon="mdi-information-outline">
                    <v-row density="compact">
                        <v-col cols="12" sm="6"><v-autocomplete v-model="form.document_type_code" :items="type_items" item-title="title" item-value="value" :label="t('immo.upload.type')" :disabled="!can_write" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="form.doc_date" type="date" :label="t('immo.upload.doc_date')" :disabled="!can_write" /></v-col>
                        <v-col cols="12"><v-text-field v-model="form.title" :label="t('immo.upload.name')" :disabled="!can_write" /></v-col>
                    </v-row>
                    <div class="immo-doc__facts">
                        <span>{{ doc.original_name }}</span>
                        <span v-if="doc.file_size">{{ fileSize(doc.file_size) }}</span>
                        <span v-if="doc.retention_until">{{ t('immo.documents.file.keep_until', { date: formatDate(doc.retention_until) }) }}</span>
                        <span v-if="doc.legal_hold"><v-icon icon="mdi-lock-outline" size="x-small" /> {{ t('immo.documents.file.legal_hold') }}</span>
                    </div>
                    <div v-if="dirty" class="immo-doc__save">
                        <v-btn variant="text" size="small" @click="reset_form">{{ t('immo.cancel') }}</v-btn>
                        <v-btn color="primary" variant="flat" :loading="saving" @click="save_data">{{ t('immo.save') }}</v-btn>
                    </div>
                </section-card>

                <section-card :title="t('immo.documents.doc.links')" icon="mdi-link-variant" class="mt-4">
                    <ul v-if="links.length" class="immo-doc__links">
                        <li v-for="l in links" :key="l.id">
                            <immo-ref-link :entity_type="l.entity_type" :entity_id="l.entity_id" />
                            <span class="immo-doc__role">{{ catLabel('document_link_roles_immo', l.role_code, l.role_code) }}</span>
                            <v-btn v-if="can_write" icon="mdi-link-off" size="x-small" variant="text" :aria-label="t('immo.documents.doc.unlink')" @click="unlink(l)" />
                        </li>
                    </ul>
                    <p v-else class="immo-doc__muted">{{ t('immo.documents.link.none') }}</p>
                    <template v-if="can_write">
                        <h4 class="immo-doc__h">{{ t('immo.documents.doc.add_link') }}</h4>
                        <immo-link-picker v-model="new_links" hide_empty />
                        <v-btn v-if="new_links.length" color="primary" variant="tonal" class="mt-2" :loading="linking" @click="add_links">{{ t('immo.documents.doc.attach', { n: new_links.length }) }}</v-btn>
                    </template>
                </section-card>

                <section-card :title="t('immo.documents.doc.reading')" icon="mdi-text-recognition" class="mt-4">
                    <template v-if="is_einvoice_candidate && !latest_extraction">
                        <p class="immo-doc__muted">{{ t('immo.documents.doc.einvoice_text') }}</p>
                        <v-btn color="primary" variant="tonal" prepend-icon="mdi-file-xml-box" :loading="reading" :disabled="!store.can('document.write')" data-test="einvoice-read" @click="read_einvoice">{{ t('immo.documents.doc.einvoice_read') }}</v-btn>
                    </template>
                    <template v-if="!latest_extraction">
                        <immo-ai-consent :owner_id="doc.owner_id" @status="onAi" />
                        <v-alert v-if="job && ['queued', 'running', 'awaiting_consent'].includes(job.status_code)" type="info" variant="tonal" density="compact" class="mt-3">
                            {{ t(`immo.documents.doc.job_${job.status_code}`) }}
                        </v-alert>
                        <v-alert v-else-if="job && ['error', 'blocked'].includes(job.status_code)" type="warning" variant="tonal" density="compact" class="mt-3">
                            {{ t('immo.documents.doc.job_failed', { reason: job.message || job.error_code || job.status_code }) }}
                        </v-alert>
                        <div v-if="ai_ok && store.can('ai.use')" class="immo-doc__enqueue">
                            <details class="immo-doc__details">
                                <summary>{{ t('immo.documents.doc.target_title') }}</summary>
                                <p class="immo-doc__muted">{{ t('immo.documents.doc.target_hint') }}</p>
                                <immo-link-picker v-model="target" />
                            </details>
                            <v-btn color="primary" variant="flat" prepend-icon="mdi-auto-fix" :loading="enqueueing" data-test="enqueue" @click="enqueue">{{ t('immo.documents.doc.read_now') }}</v-btn>
                        </div>
                        <p v-else-if="!ai_ok" class="immo-doc__muted">{{ t('immo.documents.doc.manual_hint') }}</p>
                    </template>
                    <template v-else>
                        <div v-if="doc.extractions.length > 1" class="immo-doc__versions">
                            <v-select v-model="extraction_id" :items="extraction_items" item-title="title" item-value="value" :label="t('immo.documents.doc.extraction')" />
                        </div>
                        <immo-extraction-review :key="extraction_id" :extraction_id="extraction_id" :document="doc" @applied="load" @goto_page="p => (page = p)" />
                    </template>
                </section-card>
            </v-col>
        </v-row>

        <v-dialog v-model="extra_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.documents.doc.extra_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="extra_open = false" /></v-card-title>
                <v-card-text>{{ t('immo.documents.doc.extra_text') }}</v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="extra_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" data-test="extra-confirm" @click="enqueue(true)">{{ t('immo.documents.doc.extra_confirm') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
        <v-dialog v-model="delete_open" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.documents.doc.delete_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="delete_open = false" /></v-card-title>
                <v-card-text>
                    <p>{{ t('immo.documents.doc.delete_text') }}</p>
                    <v-text-field v-model="delete_reason" :label="t('immo.documents.doc.delete_reason')" autofocus />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="delete_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="error" variant="flat" :disabled="delete_reason.length < 3" :loading="deleting" @click="remove">{{ t('immo.delete') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatDateTime } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { tableOfType } from '../../composables/useImmoRefs.js'
import ImmoRefLink from '../../components/immo-ref-link.vue'
import ImmoLinkPicker from '../../components/documents/immo-link-picker.vue'
import ImmoAiConsent from '../../components/documents/immo-ai-consent.vue'
import ImmoDocumentViewer from '../../components/documents/immo-document-viewer.vue'
import ImmoDocumentFlow from '../../components/documents/immo-document-flow.vue'
import ImmoExtractionReview from '../../components/documents/immo-extraction-review.vue'
import { fileSize, isXml, parseEinvoiceXml, fetchDocumentBlob } from '../../components/documents/documents.lib.js'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const store = immoStore()

const doc = ref(null)
const links = ref([])
const loading = ref(false)
const error = ref(null)
const page = ref(0)
const form = reactive({ document_type_code: null, doc_date: '', title: '' })
const saving = ref(false)
const type_items = ref([])
const new_links = ref([])
const linking = ref(false)
const ai_ok = ref(false)
const target = ref([])
const enqueueing = ref(false)
const reading = ref(false)
const job = ref(null)
const extraction_id = ref(null)
const delete_open = ref(false)
const extra_open = ref(false)
const delete_reason = ref('')
const deleting = ref(false)
let poll = null

const id = computed(() => Number(route.params.id))
const can_write = computed(() => store.can('document.write'))
const latest_extraction = computed(() => (doc.value?.extractions || []).find(e => e.id === extraction_id.value) || null)
const subtitle = computed(() => doc.value ? [catLabel('document_types_immo', doc.value.document_type_code, doc.value.document_type_code), doc.value.created_at ? t('immo.documents.doc.stored_on', { date: formatDateTime(doc.value.created_at) }) : ''].filter(Boolean).join(' · ') : '')
const dirty = computed(() => doc.value && (form.document_type_code !== doc.value.document_type_code || (form.doc_date || '') !== (doc.value.doc_date || '') || (form.title || '') !== (doc.value.title || '')))
const is_einvoice_candidate = computed(() => doc.value && (doc.value.document_type_code === 'einvoice' || isXml(doc.value.mime_type, doc.value.original_name)))
const extraction_items = computed(() => (doc.value?.extractions || []).map(e => ({ value: e.id, title: `#${e.id} · ${catLabel('extraction_statuses_immo', e.status_code, e.status_code)} · ${formatDateTime(e.created_at)}` })))

function reset_form() {
    form.document_type_code = doc.value?.document_type_code || null
    form.doc_date = doc.value?.doc_date || ''
    form.title = doc.value?.title || ''
}

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('immoDocumentsGet', { id: id.value })
        doc.value = { ...res.document, extractions: res.extractions || [] }
        links.value = (res.links || []).filter(l => !l.valid_to)
        // vorrangig die jüngste offene Auslesung, sonst die jüngste nicht ersetzte, sonst irgendeine
        const newest = (list) => [...list].sort((a, b) => b.id - a.id)[0]
        const exs = doc.value.extractions
        const first = newest(exs.filter(e => ['proposed', 'in_review', 'partially_applied'].includes(e.status_code))) || newest(exs.filter(e => e.status_code !== 'superseded')) || newest(exs)
        if (!doc.value.extractions.some(e => e.id === extraction_id.value)) extraction_id.value = first?.id ?? null
        reset_form()
        await load_job()
    } catch (e) { error.value = e } finally { loading.value = false }
}

async function load_job() {
    try {
        const res = await store.immoCall('entityList', { entity: 'ai_jobs_immo', limit: 1, columns: ['status_code', 'kind_code', 'error_code', 'message', 'extraction_id'], filter: [{ column: 'document_id', op: 'eq', value: id.value }], sort: [{ column: 'id', dir: 'desc' }] })
        job.value = res.rows?.[0]?.values || null
    } catch { job.value = null }
    schedule_poll()
}

function schedule_poll() {
    clearTimeout(poll)
    const active = job.value && ['queued', 'running', 'awaiting_consent'].includes(job.value.status_code) && !(doc.value?.extractions || []).length
    if (active) poll = setTimeout(load, 5000)
}

async function loadTypes() {
    try {
        const res = await store.immoCall('entityList', { entity: 'document_types_immo', limit: 200, columns: ['code', 'name', 'active'] })
        type_items.value = (res.rows || []).filter(r => r.values.active !== false).map(r => ({ value: r.key, title: catLabel('document_types_immo', r.key, r.label) }))
    } catch { type_items.value = [] }
}

function onAi(s) { ai_ok.value = !!s.ok }

async function save_data() {
    saving.value = true
    try {
        const values = {}
        if (form.document_type_code !== doc.value.document_type_code) values.document_type_code = form.document_type_code
        if ((form.doc_date || '') !== (doc.value.doc_date || '')) values.doc_date = form.doc_date || null
        if ((form.title || '') !== (doc.value.title || '')) values.title = form.title || null
        await store.immoCall('entitySave', { entity: 'documents_immo', id: id.value, values })
        toast.success(t('immo.saved'))
        await load()
    } catch (e) { store.showError(e) } finally { saving.value = false }
}

async function add_links() {
    linking.value = true
    try {
        for (const l of new_links.value) await store.immoCall('immoDocumentsLink', { document_id: id.value, entity_type: l.entity_type, entity_id: l.entity_id })
        new_links.value = []
        await load()
    } catch (e) { store.showError(e) } finally { linking.value = false }
}

async function unlink(l) {
    try { await store.immoCall('immoDocumentsUnlink', { link_id: l.id }); await load() } catch (e) { store.showError(e) }
}

async function enqueue(confirmed = false) {
    extra_open.value = false
    enqueueing.value = true
    try {
        const owner = doc.value.owner_id ? { owner_id: doc.value.owner_id } : {}
        const existing = {}
        for (const l of target.value) { const table = tableOfType(l.entity_type); if (table) existing[table] = l.entity_id }
        const kind = doc.value.document_type_code === 'meter_photo' ? 'meter_photo' : 'extract'
        await store.immoCall('immoAiEnqueue', { kind, document_ids: [id.value], ...owner, context: { ...owner, ...(confirmed === true ? { confirm_extra: true } : {}), ...(Object.keys(existing).length ? { existing } : {}) } })
        toast.success(t('immo.documents.doc.queued'))
        await load()
    } catch (e) {
        // Dokumenttypen mit Daten Dritter verlangen einmal eine ausdrückliche Bestätigung
        if (e?.code === 'IMMO_EXTRA_CONFIRMATION_REQUIRED') extra_open.value = true
        else store.showError(e)
    } finally { enqueueing.value = false }
}

async function read_einvoice() {
    reading.value = true
    try {
        const blob = await fetchDocumentBlob(id.value, 'attachment')
        const data = parseEinvoiceXml(await blob.text())
        if (!data) { toast.error(t('immo.documents.intake.einvoice_unreadable')); return }
        const ctx = {}
        for (const l of links.value) {
            if (l.entity_type === 'building') ctx.building_id = l.entity_id
            if (l.entity_type === 'supply_contract') ctx.supply_contract_id = l.entity_id
            if (l.entity_type === 'meter_point') ctx.meter_point_id = l.entity_id
        }
        await store.immoCall('immoEinvoicePropose', { document_id: id.value, data, context: ctx })
        toast.success(t('immo.documents.intake.einvoice_read'))
        await load()
    } catch (e) { store.showError(e) } finally { reading.value = false }
}

async function remove() {
    deleting.value = true
    try {
        await store.immoCall('immoDocumentsDelete', { id: id.value, reason: delete_reason.value })
        toast.success(t('immo.deleted'))
        router.push({ name: 'immo-documents' })
    } catch (e) { store.showError(e); delete_open.value = false } finally { deleting.value = false }
}

onMounted(() => { loadTypes(); load() })
watch(id, load)
onBeforeUnmount(() => clearTimeout(poll))
</script>

<style scoped>
.immo-doc__left { align-self: flex-start; }
@media (min-width: 960px) { .immo-doc__left { position: sticky; top: var(--oserp-gap); } }
.immo-doc__facts { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs) var(--oserp-gap); color: var(--oserp-text-muted); font-size: 0.85em; margin-top: var(--oserp-gap-sm); }
.immo-doc__save { display: flex; justify-content: flex-end; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap-sm); }
.immo-doc__links { list-style: none; margin: 0 0 var(--oserp-gap-sm); padding: 0; display: grid; gap: var(--oserp-gap-xs); }
.immo-doc__links li { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); min-width: 0; overflow-wrap: anywhere; }
.immo-doc__role { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-doc__muted { color: var(--oserp-text-muted); font-size: 0.9em; }
.immo-doc__h { margin: var(--oserp-gap) 0 var(--oserp-gap-xs); font-size: 0.95em; }
.immo-doc__enqueue { display: grid; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap); justify-items: start; }
.immo-doc__details { width: 100%; }
.immo-doc__details summary { cursor: pointer; }
.immo-doc__versions { margin-bottom: var(--oserp-gap-sm); }
</style>
