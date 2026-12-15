<!-- src/features/immo/views/documents/immo.letter.vue -->
<!--
    Ein Schreiben (Brief, E-Mail, Eingang): Text mit Live-Vorschau, fehlende Angaben nachtragen, Anhänge aus der Akte,
    Formprüfung (Schriftform / Textform, Zugangsnachweis) über die Rechtsprüfung, Versandweg und Einreihung zum Versand,
    danach Versandstand, Zugang (Zugangsfiktion laut Regel) und Antworten. Ungelöste Platzhalter sperren den Versand.
    Der eigentliche Versand läuft im Versanddienst; bis dahin steht das Schreiben „wartet auf Versanddienst“.
-->
<template>
    <div class="immo-lt-page">
        <page-header :title="comm ? (comm.subject_plain || catLabel('communication_types_immo', comm.type_code, comm.type_code)) : t('immo.documents.letter.title')" :subtitle="subtitle" :back-to="{ name: 'immo-letters' }">
            <template v-if="comm">
                <v-chip size="small" variant="tonal">{{ catLabel('communication_statuses_immo', comm.status_code, comm.status_code) }}</v-chip>
                <v-chip v-if="comm.is_legally_relevant" size="small" variant="tonal" prepend-icon="mdi-scale-balance">{{ t('immo.documents.letter.legal') }}</v-chip>
            </template>
        </page-header>

        <v-progress-linear v-if="loading && !comm" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <v-row v-else-if="comm">
            <v-col cols="12" md="7">
                <section-card :title="t('immo.documents.letter.text')" icon="mdi-text-box-outline">
                    <template v-if="is_draft && store.can('letter.write')" #actions>
                        <v-btn size="small" variant="text" :prepend-icon="editing ? 'mdi-eye-outline' : 'mdi-pencil-outline'" @click="toggle_edit">{{ editing ? t('immo.documents.letter.preview') : t('immo.edit') }}</v-btn>
                    </template>
                    <v-alert v-if="comm.ai_drafted && !ai_reviewed" type="warning" variant="tonal" density="compact" class="mb-3">
                        {{ t('immo.documents.letter.ai_review') }}
                        <template v-if="is_draft" #append><v-btn size="small" variant="tonal" :loading="busy" @click="mark_reviewed">{{ t('immo.documents.letter.ai_reviewed') }}</v-btn></template>
                    </v-alert>
                    <template v-if="editing">
                        <v-text-field v-model="edit_subject" :label="t('immo.documents.letter.subject')" />
                        <v-textarea v-model="edit_body" :label="t('immo.documents.letter.body')" :hint="t('immo.documents.letter.body_hint')" persistent-hint rows="10" auto-grow />
                        <div class="immo-lt-page__row">
                            <v-btn variant="text" size="small" @click="editing = false">{{ t('immo.cancel') }}</v-btn>
                            <v-btn color="primary" variant="flat" :loading="busy" @click="save_text">{{ t('immo.save') }}</v-btn>
                        </div>
                    </template>
                    <immo-letter-text v-else :html="comm.body || ''" :subject="comm.subject || ''" :labels="placeholder_names" />
                </section-card>

                <section-card v-if="is_draft && unresolved.length" :title="t('immo.documents.letter.missing_title', { n: unresolved.length })" icon="mdi-alert-circle-outline" class="mt-4">
                    <p class="immo-lt-page__muted">{{ t('immo.documents.letter.missing_hint') }}</p>
                    <v-row density="compact">
                        <v-col v-for="code in unresolved" :key="code" cols="12" sm="6">
                            <v-text-field v-model="values[code]" :type="input_type(code)" :label="placeholder_names[code] || code" :hint="code" :data-placeholder="code" />
                        </v-col>
                    </v-row>
                    <div class="immo-lt-page__row">
                        <v-btn color="primary" variant="flat" :disabled="!filled_values" :loading="busy" data-test="fill-values" @click="fill">{{ t('immo.documents.letter.fill') }}</v-btn>
                    </div>
                </section-card>
                <v-alert v-else-if="is_draft" type="success" variant="tonal" density="compact" class="mt-4">{{ t('immo.documents.letter.all_resolved') }}</v-alert>

                <section-card :title="t('immo.documents.letter.attachments')" icon="mdi-paperclip" class="mt-4">
                    <ul v-if="attachments.length" class="immo-lt-page__atts">
                        <li v-for="a in attachments" :key="a.id">
                            <router-link :to="{ name: 'immo-document', params: { id: String(a.id) } }">{{ a.title || ('#' + a.id) }}</router-link>
                            <span class="immo-lt-page__muted">{{ catLabel('document_types_immo', a.document_type_code, a.document_type_code) }}</span>
                            <v-btn v-if="is_draft" icon="mdi-link-off" size="x-small" variant="text" :aria-label="t('immo.documents.doc.unlink')" @click="detach(a)" />
                        </li>
                    </ul>
                    <p v-else class="immo-lt-page__muted">{{ t('immo.documents.letter.no_attachments') }}</p>
                    <template v-if="is_draft && store.can('document.write')">
                        <v-autocomplete v-model="pick_doc" v-model:search="doc_search" :items="doc_hits" item-title="label" item-value="key" return-object no-filter clearable :label="t('immo.documents.letter.attach_from_file')" :no-data-text="t('immo.documents.link.no_hits')" @update:model-value="attach" />
                        <v-btn size="small" variant="text" prepend-icon="mdi-upload" @click="upload_open = true">{{ t('immo.documents.letter.attach_upload') }}</v-btn>
                    </template>
                </section-card>
            </v-col>

            <v-col cols="12" md="5">
                <section-card v-if="is_draft" :title="t('immo.documents.letter.check_send')" icon="mdi-send-check-outline">
                    <v-alert v-if="form_req" type="info" variant="tonal" density="compact" class="mb-3">
                        <strong>{{ form_req.label }}</strong>
                        <template v-if="form_req.hint"><br>{{ form_req.hint }}</template>
                    </v-alert>
                    <v-select v-model="send.channel_code" :items="channel_items" item-title="title" item-value="value" :label="t('immo.documents.letter.channel')" clearable :hint="channel_hint" persistent-hint data-test="channel" />
                    <v-select v-model="send.proof_code" :items="proof_items" item-title="title" item-value="value" :label="t('immo.documents.letter.proof')" clearable :hint="proof_hint" persistent-hint class="mt-2" />
                    <v-text-field v-if="manual_channel" v-model="send.sent_at" type="datetime-local" :label="t('immo.documents.letter.sent_at')" :hint="t('immo.documents.letter.sent_at_hint')" persistent-hint class="mt-2" />
                    <v-checkbox v-if="manual_channel" v-model="send.mark_sent" :label="t('immo.documents.letter.already_sent')" hide-details />

                    <v-alert v-if="send_result?.blocked" type="error" variant="tonal" density="compact" class="mt-3">
                        <strong>{{ t('immo.documents.letter.blocked') }}</strong>
                        <ul class="immo-lt-page__block"><li v-for="(b, i) in send_result.blocking" :key="i">{{ b.message }}</li></ul>
                    </v-alert>
                    <v-alert v-else-if="send_result?.sent || send_result?.dispatch_ids?.length" type="success" variant="tonal" density="compact" class="mt-3">{{ t('immo.documents.letter.queued_ok') }}</v-alert>

                    <div class="immo-lt-page__row">
                        <v-btn variant="tonal" size="small" prepend-icon="mdi-scale-balance" data-test="compliance" @click="compliance_open = true">{{ t('immo.documents.letter.check_form') }}</v-btn>
                        <v-btn color="primary" variant="flat" prepend-icon="mdi-send-outline" :loading="busy" :disabled="!can_send" data-test="send" @click="do_send">{{ t('immo.documents.letter.enqueue') }}</v-btn>
                    </div>
                    <p v-if="unresolved.length" class="immo-lt-page__muted">{{ t('immo.documents.letter.send_blocked_placeholders') }}</p>
                    <p v-if="!store.can('letter.send')" class="immo-lt-page__muted">{{ t('immo.documents.letter.no_send_right') }}</p>
                </section-card>

                <section-card v-if="dispatches.length" :title="t('immo.documents.letter.dispatch')" icon="mdi-truck-delivery-outline" :class="{ 'mt-4': is_draft }">
                    <div v-for="d in dispatches" :key="d.id" class="immo-lt-page__dispatch">
                        <div class="immo-lt-page__dispatch-head">
                            <strong>{{ catLabel('dispatch_channels_immo', d.channel_code, d.channel_code) }}</strong>
                            <v-chip size="x-small" variant="tonal" :color="d.status_code === 'delivered' ? 'success' : ['returned', 'bounced', 'failed'].includes(d.status_code) ? 'error' : undefined">{{ catLabel('dispatch_statuses_immo', d.status_code, d.status_code) }}</v-chip>
                        </div>
                        <p v-if="d.status_code === 'queued'" class="immo-lt-page__wait"><v-icon icon="mdi-timer-sand" size="small" /> {{ t('immo.documents.letter.waiting_service') }}</p>
                        <dl class="immo-lt-page__facts">
                            <template v-if="d.sent_at"><dt>{{ t('immo.documents.letter.f_sent') }}</dt><dd>{{ formatDateTime(d.sent_at) }}</dd></template>
                            <template v-if="d.delivered_at"><dt>{{ t('immo.documents.letter.f_delivered') }}</dt><dd>{{ formatDateTime(d.delivered_at) }}</dd></template>
                            <template v-if="d.delivery_proof_code"><dt>{{ t('immo.documents.letter.proof') }}</dt><dd>{{ catLabel('delivery_proof_types_immo', d.delivery_proof_code, d.delivery_proof_code) }}</dd></template>
                            <template v-if="d.legal_receipt_at"><dt>{{ t('immo.documents.letter.f_receipt') }}</dt><dd><strong>{{ formatDate(d.legal_receipt_at) }}</strong></dd></template>
                            <template v-if="d.deadline_date"><dt>{{ t('immo.documents.letter.f_deadline') }}</dt><dd>{{ formatDate(d.deadline_date) }}</dd></template>
                        </dl>
                        <p v-if="receipts[d.id]" class="immo-lt-page__muted">{{ receipt_text(receipts[d.id]) }}</p>
                        <div v-if="store.can('letter.send')" class="immo-lt-page__row">
                            <v-btn size="x-small" variant="text" prepend-icon="mdi-calendar-check-outline" @click="calc_receipt(d)">{{ t('immo.documents.letter.calc_receipt') }}</v-btn>
                            <v-btn size="x-small" variant="tonal" prepend-icon="mdi-clipboard-text-clock-outline" @click="event_for = d; event_open = true">{{ t('immo.documents.letter.add_event') }}</v-btn>
                        </div>
                    </div>
                </section-card>

                <section-card :title="t('immo.documents.letter.related')" icon="mdi-link-variant" class="mt-4">
                    <ul class="immo-lt-page__atts">
                        <li v-for="l in links" :key="l.entity_type + l.entity_id"><immo-ref-link :entity_type="l.entity_type" :entity_id="l.entity_id" /></li>
                    </ul>
                    <p v-if="comm.answer_due_on" class="immo-lt-page__muted">{{ t('immo.documents.letter.answer_until', { date: formatDate(comm.answer_due_on) }) }}</p>
                    <v-btn v-if="comm.direction_code === 'out' && !is_draft && store.can('letter.write')" size="small" variant="tonal" prepend-icon="mdi-reply-outline" class="mt-2" @click="reply_open = true">{{ t('immo.documents.letter.record_reply') }}</v-btn>
                    <v-btn size="small" variant="text" prepend-icon="mdi-folder-open-outline" class="mt-2" :to="{ name: 'immo-letters', query: { tab: 'file', entity_type: links[0]?.entity_type, entity_id: links[0] ? String(links[0].entity_id) : undefined } }" :disabled="!links.length">{{ t('immo.documents.letter.open_file') }}</v-btn>
                </section-card>
            </v-col>
        </v-row>

        <v-dialog v-model="compliance_open" max-width="760" scrollable>
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.documents.letter.check_form') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="compliance_open = false" /></v-card-title>
                <v-card-text><immo-compliance-panel entity_type="communication" :entity_id="Number(id)" auto_run /></v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="compliance_open = false">{{ t('immo.close') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="event_open" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.documents.letter.add_event') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="event_open = false" /></v-card-title>
                <v-card-text>
                    <v-select v-model="event.event_code" :items="event_items" item-title="title" item-value="value" :label="t('immo.documents.letter.event')" />
                    <v-text-field v-model="event.event_at" type="datetime-local" :label="t('immo.documents.letter.event_at')" />
                    <v-select v-model="event.proof_code" :items="proof_items" item-title="title" item-value="value" :label="t('immo.documents.letter.proof')" clearable />
                    <v-text-field v-model="event.proof_reference" :label="t('immo.documents.letter.proof_reference')" />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="event_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!event.event_code" :loading="busy" @click="save_event">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <immo-letter-receive-dialog v-model="reply_open" :defaults="{ in_reply_to_id: Number(id), entity_links: links }" @saved="onReply" />
        <immo-upload-dialog v-model="upload_open" :link="{ entity_type: 'communication', entity_id: Number(id) }" @uploaded="load_attachments" />
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatDateTime } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoRefLink from '../../components/immo-ref-link.vue'
import ImmoUploadDialog from '../../components/immo-upload-dialog.vue'
import ImmoCompliancePanel from '../../components/compliance/immo-compliance-panel.vue'
import ImmoLetterText from '../../components/documents/immo-letter-text.vue'
import ImmoLetterReceiveDialog from '../../components/documents/immo-letter-receive-dialog.vue'
import { letterPlainText, letterToHtml, letterParagraphs, searchDocuments } from '../../components/documents/documents.lib.js'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const store = immoStore()

const comm = ref(null)
const links = ref([])
const dispatches = ref([])
const unresolved = ref([])
const attachments = ref([])
const loading = ref(false)
const error = ref(null)
const busy = ref(false)
const editing = ref(false)
const edit_subject = ref('')
const edit_body = ref('')
const values = reactive({})
const placeholders = ref({})
const channels = ref([])
const proofs = ref([])
const event_codes = ref([])
const letter_type = ref(null)
const send = reactive({ channel_code: null, proof_code: null, sent_at: '', mark_sent: false })
const send_result = ref(null)
const receipts = reactive({})
const compliance_open = ref(false)
const event_open = ref(false)
const event_for = ref(null)
const event = reactive({ event_code: null, event_at: '', proof_code: null, proof_reference: '' })
const reply_open = ref(false)
const upload_open = ref(false)
const pick_doc = ref(null)
const doc_search = ref('')
const doc_hits = ref([])
let doc_timer = null

const id = computed(() => Number(route.params.id))
const is_draft = computed(() => comm.value?.status_code === 'draft')
const ai_reviewed = computed(() => comm.value?.extra?.ai_reviewed === true)
const placeholder_names = computed(() => Object.fromEntries(Object.entries(placeholders.value).map(([k, v]) => [k, v.name])))
const filled_values = computed(() => unresolved.value.some(c => values[c]))
const channel_items = computed(() => channels.value.map(c => ({ value: c.code, title: catLabel('dispatch_channels_immo', c.code, c.name) })))
const proof_items = computed(() => proofs.value.map(c => ({ value: c.code, title: catLabel('delivery_proof_types_immo', c.code, c.name) })))
const event_items = computed(() => event_codes.value.map(c => ({ value: c.code, title: catLabel('dispatch_event_codes_immo', c.code, c.name) })))
const chosen_channel = computed(() => channels.value.find(c => c.code === send.channel_code) || null)
const manual_channel = computed(() => chosen_channel.value && !chosen_channel.value.is_electronic)
const channel_hint = computed(() => chosen_channel.value?.note || '')
const proof_hint = computed(() => proofs.value.find(p => p.code === send.proof_code)?.note || '')
const can_send = computed(() => is_draft.value && !unresolved.value.length && store.can('letter.send'))
const form_req = computed(() => letter_type.value && letter_type.value.form_requirement_code && letter_type.value.form_requirement_code !== 'none'
    ? { label: t('immo.documents.letter.form_needed', { form: letter_type.value.form_label }), hint: letter_type.value.legal_basis_note }
    : null)
const subtitle = computed(() => comm.value ? [catLabel('communication_directions_immo', comm.value.direction_code, ''), comm.value.recipient_summary || comm.value.sender_name, formatDateTime(comm.value.occurred_at)].filter(Boolean).join(' · ') : '')

function input_type(code) {
    const dt = placeholders.value[code]?.data_type_code
    return dt === 'date' ? 'date' : 'text'
}

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('immoCommunicationGet', { communication_id: id.value })
        const c = res.communication
        comm.value = { ...c, subject_plain: letterParagraphs(c.subject || '')[0]?.map(p => p.text ?? '…').join('') || '' }
        links.value = res.links || []
        dispatches.value = res.dispatches || []
        unresolved.value = (res.unresolved || []).filter(x => !x.startsWith('block:'))
        for (const k of Object.keys(values)) delete values[k]
        send.channel_code = send.channel_code || c.extra?.channel_code || null
        await Promise.all([load_attachments(), load_letter_type(c.letter_type_code)])
    } catch (e) { error.value = e } finally { loading.value = false }
}

async function load_letter_type(code) {
    letter_type.value = null
    if (!code) return
    try {
        const res = await store.immoCall('entityGet', { entity: 'letter_types_immo', id: code })
        const v = res.values || {}
        letter_type.value = { ...v, form_label: res.labels?.form_requirement_code || v.form_requirement_code, legal_basis_note: v.legal_basis || v.note || '' }
    } catch { letter_type.value = null }
}

async function load_attachments() {
    try {
        const res = await store.immoCall('immoDocumentsList', { entity_type: 'communication', entity_id: id.value })
        attachments.value = res.documents || []
    } catch { attachments.value = [] }
}

async function load_static() {
    try {
        const [ph, ch, pr, ev] = await store.immoBatch([
            { fn: 'entityList', payload: { entity: 'placeholder_catalog_immo', limit: 300, columns: ['code', 'name', 'data_type_code'] } },
            { fn: 'entityList', payload: { entity: 'dispatch_channels_immo', limit: 50, columns: ['code', 'name', 'active', 'is_electronic', 'note'] } },
            { fn: 'entityList', payload: { entity: 'delivery_proof_types_immo', limit: 50, columns: ['code', 'name', 'active', 'note'] } },
            { fn: 'entityList', payload: { entity: 'dispatch_event_codes_immo', limit: 50, columns: ['code', 'name', 'active'] } },
        ])
        placeholders.value = Object.fromEntries((ph.rows || []).map(r => [r.values.code, r.values]))
        channels.value = (ch.rows || []).filter(r => r.values.active !== false).map(r => ({ ...r.values, code: r.key, name: r.label }))
        proofs.value = (pr.rows || []).filter(r => r.values.active !== false).map(r => ({ ...r.values, code: r.key, name: r.label }))
        event_codes.value = (ev.rows || []).filter(r => r.values.active !== false).map(r => ({ code: r.key, name: r.label }))
    } catch { /* Auswahlen bleiben leer; Versand zeigt dann Fehler des Servers */ }
}

function toggle_edit() {
    editing.value = !editing.value
    if (editing.value) { edit_subject.value = letterPlainText(comm.value.subject || ''); edit_body.value = letterPlainText(comm.value.body || '') }
}

async function save_text() {
    busy.value = true
    try {
        await store.immoCall('immoCommunicationUpdate', { communication_id: id.value, subject: edit_subject.value, body_html: letterToHtml(edit_body.value) })
        editing.value = false
        toast.success(t('immo.saved'))
        await load()
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function fill() {
    busy.value = true
    try {
        const v = {}
        for (const c of unresolved.value) if (values[c]) v[c] = values[c]
        await store.immoCall('immoCommunicationUpdate', { communication_id: id.value, values: v })
        toast.success(t('immo.saved'))
        await load()
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function mark_reviewed() {
    busy.value = true
    try { await store.immoCall('immoCommunicationUpdate', { communication_id: id.value, ai_reviewed: true }); await load() } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function do_send() {
    busy.value = true
    send_result.value = null
    try {
        const p = { communication_id: id.value }
        if (send.channel_code) p.channel_code = send.channel_code
        if (send.proof_code) p.proof_code = send.proof_code
        if (manual_channel.value && send.mark_sent) { p.mark_sent = true; if (send.sent_at) p.sent_at = new Date(send.sent_at).toISOString() }
        const res = await store.immoCall('immoCommunicationSend', p)
        send_result.value = res
        if (res.blocked) { compliance_open.value = true } else toast.success(t('immo.documents.letter.queued_ok'))
        await load()
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function calc_receipt(d) {
    try { receipts[d.id] = await store.immoCall('immoDispatchReceipt', { dispatch_id: d.id }); await load() } catch (e) { store.showError(e) }
}
const receipt_text = (r) => r.legal_receipt_at ? t('immo.documents.letter.receipt_result', { date: formatDate(r.legal_receipt_at), rule: r.rule_code ? catLabel('receipt_rules_immo', r.rule_code, r.rule_code) : '' }) : t('immo.documents.letter.receipt_none')

async function save_event() {
    busy.value = true
    try {
        const ev = { event_code: event.event_code }
        if (event.event_at) ev.event_at = new Date(event.event_at).toISOString()
        if (event.proof_code) ev.proof_code = event.proof_code
        if (event.proof_reference) ev.proof_reference = event.proof_reference
        await store.immoCall('immoDispatchStatus', { dispatch_id: event_for.value.id, event: ev })
        event_open.value = false
        toast.success(t('immo.saved'))
        await load()
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function detach(a) {
    try { await store.immoCall('immoDocumentsUnlink', { link_id: a.link_id }); await load_attachments() } catch (e) { store.showError(e) }
}

async function attach(item) {
    if (!item) return
    try {
        await store.immoCall('immoDocumentsLink', { document_id: Number(item.key), entity_type: 'communication', entity_id: id.value, role: 'attachment' })
        pick_doc.value = null
        doc_search.value = ''
        await load_attachments()
    } catch (e) { store.showError(e) }
}

watch(doc_search, (v) => {
    clearTimeout(doc_timer)
    doc_timer = setTimeout(async () => {
        try { doc_hits.value = await searchDocuments(v || '') } catch { doc_hits.value = [] }
    }, 250)
})

function onReply(res) {
    if (res?.communication_id) router.push({ name: 'immo-letter', params: { id: String(res.communication_id) } })
}

onMounted(() => { load_static(); load() })
watch(id, load)
</script>

<style scoped>
.immo-lt-page__row { display: flex; flex-wrap: wrap; justify-content: flex-end; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap-sm); }
.immo-lt-page__muted { color: var(--oserp-text-muted); font-size: 0.9em; }
.immo-lt-page__atts { list-style: none; margin: 0 0 var(--oserp-gap-sm); padding: 0; display: grid; gap: var(--oserp-gap-xs); }
.immo-lt-page__atts li { display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.immo-lt-page__block { margin: var(--oserp-gap-xs) 0 0; padding-left: var(--oserp-gap-lg); }
.immo-lt-page__dispatch { padding-bottom: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap-sm); border-bottom: 1px solid var(--oserp-border-soft); }
.immo-lt-page__dispatch-head { display: flex; justify-content: space-between; align-items: center; gap: var(--oserp-gap-sm); }
.immo-lt-page__wait { margin: var(--oserp-gap-xs) 0; color: var(--oserp-primary-strong); }
.immo-lt-page__facts { display: grid; grid-template-columns: auto 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap); margin: var(--oserp-gap-xs) 0; font-size: 0.9em; }
.immo-lt-page__facts dt { color: var(--oserp-text-muted); }
.immo-lt-page__facts dd { margin: 0; }
</style>
