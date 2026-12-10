<!-- src/features/immo/views/documents/immo.letter-new.vue -->
<!--
    Neues Schreiben: aus einer Vorlage, als freier Text oder als KI-Entwurf – an einen Empfänger oder als Serienbrief
    an mehrere Mieter (z. B. Ankündigung der Ablesung). Es entsteht immer zuerst ein Entwurf; versendet wird erst nach
    der Prüfung auf der Seite des Schreibens.
    Vorbelegung über die Adresse: ?entity_type=contract&entity_id=5&template_code=meter_reading_request
-->
<template>
    <div class="immo-ln">
        <page-header :title="t('immo.documents.letter.new_title')" :subtitle="t('immo.documents.letter.new_subtitle')" :back-to="{ name: 'immo-letters' }" />

        <template v-if="!created">
            <section-card :title="t('immo.documents.letter.step_kind')" icon="mdi-text-box-edit-outline" class="mb-4">
                <div class="immo-ln__modes" role="radiogroup" :aria-label="t('immo.documents.letter.step_kind')">
                    <button v-for="m in modes" :key="m.key" type="button" role="radio" :aria-checked="mode === m.key" class="immo-ln__mode" :class="{ 'immo-ln__mode--on': mode === m.key }" :data-mode="m.key" @click="mode = m.key">
                        <v-icon :icon="m.icon" />
                        <strong>{{ t(`immo.documents.letter.mode_${m.key}`) }}</strong>
                        <span>{{ t(`immo.documents.letter.mode_${m.key}_hint`) }}</span>
                    </button>
                </div>

                <template v-if="mode === 'template'">
                    <v-progress-linear v-if="templates_loading" indeterminate />
                    <v-autocomplete v-model="template_id" :items="template_items" item-title="title" item-value="value" :label="t('immo.documents.letter.template')" :no-data-text="t('immo.documents.letter.no_templates')" data-test="template-select">
                        <template #item="{ props: ip, item }">
                            <v-list-item v-bind="ip" :subtitle="(item.raw ?? item).subtitle" />
                        </template>
                    </v-autocomplete>
                    <v-alert v-if="selected_template && !selected_template.is_reviewed" type="warning" variant="tonal" density="compact">{{ t('immo.documents.letter.template_unreviewed') }}</v-alert>
                    <p v-else-if="selected_template" class="immo-ln__muted">{{ t('immo.documents.letter.template_reviewed', { date: formatDate(selected_template.reviewed_on) }) }}</p>
                </template>

                <template v-else-if="mode === 'free'">
                    <v-btn-toggle v-model="free_kind" mandatory density="compact" variant="outlined" divided class="mb-3 immo-ln__toggle">
                        <v-btn value="letter" prepend-icon="mdi-mail">{{ t('immo.documents.letter.kind_letter') }}</v-btn>
                        <v-btn value="email" prepend-icon="mdi-email-outline">{{ t('immo.documents.letter.kind_email') }}</v-btn>
                    </v-btn-toggle>
                    <v-text-field v-model="subject" :label="t('immo.documents.letter.subject')" />
                    <v-textarea v-model="body" :label="t('immo.documents.letter.body')" :hint="t('immo.documents.letter.body_hint')" persistent-hint rows="8" auto-grow />
                </template>

                <template v-else>
                    <v-alert type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.documents.letter.ai_hint') }}</v-alert>
                    <v-textarea v-model="instruction" :label="t('immo.documents.letter.ai_instruction')" :placeholder="t('immo.documents.letter.ai_example')" rows="3" auto-grow />
                    <immo-ai-consent :owner_id="store.owner_id" compact />
                </template>
            </section-card>

            <section-card v-if="mode !== 'ai'" :title="t('immo.documents.letter.step_to')" icon="mdi-account-multiple-outline" class="mb-4">
                <v-btn-toggle v-model="audience" mandatory density="compact" variant="outlined" divided class="mb-3 immo-ln__toggle">
                    <v-btn value="one" prepend-icon="mdi-account-outline" data-audience="one">{{ t('immo.documents.letter.to_one') }}</v-btn>
                    <v-btn value="many" prepend-icon="mdi-account-multiple-outline" data-audience="many">{{ t('immo.documents.letter.to_many') }}</v-btn>
                </v-btn-toggle>
                <p class="immo-ln__muted">{{ t(audience === 'one' ? 'immo.documents.letter.to_one_hint' : 'immo.documents.letter.to_many_hint') }}</p>
                <immo-link-picker v-model="targets" :only_types="target_types" />
            </section-card>

            <section-card v-if="mode !== 'ai'" :title="t('immo.documents.letter.step_way')" icon="mdi-send-outline" class="mb-4">
                <v-row density="compact">
                    <v-col cols="12" sm="6"><v-select v-model="channel_code" :items="channel_items" item-title="title" item-value="value" :label="t('immo.documents.letter.channel')" clearable :hint="t('immo.documents.letter.channel_hint')" persistent-hint /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="answer_due_on" type="date" :label="t('immo.documents.letter.answer_due')" /></v-col>
                </v-row>
            </section-card>

            <v-alert v-if="problem" type="warning" variant="tonal" density="compact" class="mb-3">{{ problem }}</v-alert>
            <div class="immo-ln__actions">
                <v-btn variant="text" :to="{ name: 'immo-letters' }">{{ t('immo.cancel') }}</v-btn>
                <v-btn v-if="mode === 'ai'" color="primary" variant="flat" prepend-icon="mdi-auto-fix" :loading="busy" :disabled="!instruction || !store.can('ai.use')" data-test="ai-request" @click="request_ai">{{ t('immo.documents.letter.ai_request') }}</v-btn>
                <v-btn v-else color="primary" variant="flat" prepend-icon="mdi-file-edit-outline" :loading="busy" :disabled="!can_create" data-test="create-draft" @click="create">
                    {{ audience === 'many' ? t('immo.documents.letter.create_batch') : t('immo.documents.letter.create') }}
                </v-btn>
            </div>
        </template>

        <section-card v-else :title="t('immo.documents.letter.batch_done', { n: created.recipients.length })" icon="mdi-email-multiple-outline">
            <v-alert v-if="created.skipped?.length" type="warning" variant="tonal" density="compact" class="mb-3">{{ t('immo.documents.letter.skipped', { n: created.skipped.length }) }}</v-alert>
            <ul class="immo-ln__results">
                <li v-for="r in created.recipients" :key="r.communication_id">
                    <router-link :to="{ name: 'immo-letter', params: { id: String(r.communication_id) } }">{{ r.recipient }}</router-link>
                    <span v-if="r.unresolved?.length" class="immo-ln__bad">{{ t('immo.documents.letter.n_missing', { n: r.unresolved.length }) }}</span>
                    <span v-else class="immo-ln__ok">{{ t('immo.documents.letter.ready') }}</span>
                </li>
            </ul>
            <p class="immo-ln__muted">{{ t('immo.documents.letter.batch_hint') }}</p>
            <div class="immo-ln__actions">
                <v-btn variant="text" :to="{ name: 'immo-letters' }">{{ t('immo.documents.letter.to_overview') }}</v-btn>
                <v-btn v-if="created.batch_id && store.can('letter.send')" color="primary" variant="flat" prepend-icon="mdi-send-check-outline" :loading="busy" data-test="send-batch" @click="send_batch">{{ t('immo.documents.letter.send_all') }}</v-btn>
            </div>
            <ul v-if="batch_result" class="immo-ln__results">
                <li v-for="(r, i) in batch_result" :key="i">
                    <span>{{ r.recipient || ('#' + r.communication_id) }}</span>
                    <span :class="r.sent || r.queued ? 'immo-ln__ok' : 'immo-ln__bad'">{{ r.sent || r.queued ? t('immo.documents.letter.sent_queued') : (r.blocking?.[0]?.message || t('immo.documents.letter.blocked')) }}</span>
                </li>
            </ul>
        </section-card>
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { loadEntityTypes, tableOfType } from '../../composables/useImmoRefs.js'
import ImmoLinkPicker from '../../components/documents/immo-link-picker.vue'
import ImmoAiConsent from '../../components/documents/immo-ai-consent.vue'
import { letterToHtml } from '../../components/documents/documents.lib.js'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const store = immoStore()

// Sachen, die ein Schreiben als Bezug kennt (Spalte entity der Entwurfsfunktion: <art>_id)
const target_types = ['contract', 'unit', 'building', 'party', 'owner', 'settlement', 'rent_increase']
const modes = [
    { key: 'template', icon: 'mdi-file-document-edit-outline' },
    { key: 'free', icon: 'mdi-pencil-outline' },
    { key: 'ai', icon: 'mdi-auto-fix' },
]

const mode = ref('template')
const audience = ref('one')
const templates = ref([])
const templates_loading = ref(false)
const template_id = ref(null)
const free_kind = ref('letter')
const subject = ref('')
const body = ref('')
const instruction = ref('')
const targets = ref([])
const channels = ref([])
const channel_code = ref(null)
const answer_due_on = ref('')
const busy = ref(false)
const created = ref(null)
const batch_result = ref(null)

const template_items = computed(() => templates.value.map(x => ({
    value: x.id, title: x.name, subtitle: [x.letter_type_code ? catLabel('letter_types_immo', x.letter_type_code, x.letter_type_code) : '', x.is_reviewed ? t('immo.documents.letter.reviewed') : t('immo.documents.letter.not_reviewed')].filter(Boolean).join(' · '),
})))
const selected_template = computed(() => templates.value.find(x => x.id === template_id.value) || null)
const channel_items = computed(() => channels.value.map(c => ({ value: c.code, title: catLabel('dispatch_channels_immo', c.code, c.name) })))

const problem = computed(() => {
    if (!targets.value.length) return t('immo.documents.letter.need_target')
    if (mode.value === 'template' && !template_id.value) return t('immo.documents.letter.need_template')
    if (mode.value === 'free' && (!body.value.trim())) return t('immo.documents.letter.need_body')
    if (audience.value === 'one' && targets.value.length > 1) return t('immo.documents.letter.one_only')
    return ''
})
const can_create = computed(() => !problem.value && store.can('letter.write'))

function entity_of(list) {
    const e = {}
    for (const l of list) e[`${l.entity_type}_id`] = l.entity_id
    return e
}

function selection_of(list) {
    const ids = (type) => list.filter(l => l.entity_type === type).map(l => l.entity_id)
    const sel = {}
    if (ids('building')[0]) sel.building_id = ids('building')[0]
    if (ids('owner')[0]) sel.owner_id = ids('owner')[0]
    if (ids('contract').length) sel.contract_ids = ids('contract')
    if (ids('party').length) sel.party_ids = ids('party')
    return sel
}

async function create() {
    busy.value = true
    try {
        const payload = {}
        if (mode.value === 'template') payload.template_id = template_id.value
        else {
            payload.type_code = free_kind.value
            payload.letter_type_code = free_kind.value === 'email' ? 'free_email' : 'free_letter'
            payload.subject = subject.value
            payload.body = letterToHtml(body.value)
        }
        if (channel_code.value) payload.channel_code = channel_code.value
        if (answer_due_on.value) payload.answer_due_on = answer_due_on.value
        const many = audience.value === 'many' || targets.value.length > 1
        if (many) payload.selection = selection_of(targets.value)
        else payload.entity = entity_of(targets.value)
        if (store.owner_id && !many && targets.value[0]?.entity_type === 'party') payload.owner_id = store.owner_id
        const res = await store.immoCall('immoCommunicationDraft', payload)
        if (!many && res.communication_id) {
            router.push({ name: 'immo-letter', params: { id: String(res.communication_id) } })
            return
        }
        created.value = { recipients: res.recipients || [], skipped: res.skipped || [], batch_id: res.batch_id }
        if (!created.value.batch_id && created.value.recipients.length === 1) router.push({ name: 'immo-letter', params: { id: String(created.value.recipients[0].communication_id) } })
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function send_batch() {
    busy.value = true
    try {
        const res = await store.immoCall('immoCommunicationBatch', { batch_id: created.value.batch_id, ...(channel_code.value ? { channel_code: channel_code.value } : {}) })
        batch_result.value = res.results || res.recipients || res.communications || []
        toast.success(t('immo.documents.letter.batch_sent'))
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function request_ai() {
    busy.value = true
    try {
        const owner = store.owner_id ? { owner_id: store.owner_id } : {}
        await store.immoCall('immoAiEnqueue', { kind: 'letter_draft', document_ids: [], ...owner, context: { ...owner, instruction: instruction.value } })
        toast.success(t('immo.documents.letter.ai_queued'))
        mode.value = 'free'
        body.value = body.value || ''
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function loadTemplates() {
    templates_loading.value = true
    try {
        const res = await store.immoCall('immoTemplatesList', {})
        templates.value = (res.templates || []).filter(x => ['letter', 'attachment_sheet'].includes(x.template_kind_code) && !x.valid_to)
    } catch (e) { templates.value = []; if (!e.isMissing) store.showError(e) } finally { templates_loading.value = false }
}

async function loadChannels() {
    try {
        const res = await store.immoCall('entityList', { entity: 'dispatch_channels_immo', limit: 50, columns: ['code', 'name', 'active'] })
        channels.value = (res.rows || []).filter(r => r.values.active !== false).map(r => ({ code: r.key, name: r.label }))
    } catch { channels.value = [] }
}

async function applyQuery() {
    const q = route.query
    await loadEntityTypes()
    if (q.entity_type && q.entity_id && target_types.includes(q.entity_type)) {
        const table = tableOfType(q.entity_type)
        let label = ''
        try { if (table) label = (await store.immoCall('entityLookup', { entity: table, ids: [Number(q.entity_id)], limit: 1 })).items?.[0]?.label || '' } catch { /* Anzeige ohne Namen */ }
        targets.value = [{ entity_type: String(q.entity_type), entity_id: Number(q.entity_id), label }]
    }
    if (q.template_code) {
        const hit = templates.value.find(x => x.code === q.template_code)
        if (hit) template_id.value = hit.id
    }
}

watch(audience, v => { if (v === 'one' && targets.value.length > 1) targets.value = targets.value.slice(0, 1) })
onMounted(async () => { await Promise.all([loadTemplates(), loadChannels()]); await applyQuery() })
</script>

<style scoped>
.immo-ln__toggle { max-width: 100%; height: auto; }
.immo-ln__toggle :deep(.v-btn) { min-width: 0; height: auto; min-height: 44px; white-space: normal; flex: 1 1 0; }
.immo-ln__modes { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap); }
.immo-ln__mode { display: flex; flex-direction: column; align-items: flex-start; gap: var(--oserp-gap-xs); text-align: left; padding: var(--oserp-gap-sm); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); background: var(--oserp-surface); color: inherit; cursor: pointer; font: inherit; }
.immo-ln__mode span { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-ln__mode--on { border-color: var(--oserp-primary); background: var(--oserp-primary-faint); }
.immo-ln__muted { color: var(--oserp-text-muted); font-size: 0.9em; }
.immo-ln__actions { display: flex; justify-content: flex-end; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap); }
.immo-ln__results { list-style: none; margin: 0 0 var(--oserp-gap-sm); padding: 0; display: grid; gap: var(--oserp-gap-xs); }
.immo-ln__results li { display: flex; gap: var(--oserp-gap-sm); justify-content: space-between; padding: var(--oserp-gap-xs) 0; border-bottom: 1px solid var(--oserp-border-soft); }
.immo-ln__bad { color: rgb(var(--v-theme-error)); }
.immo-ln__ok { color: var(--oserp-primary-strong); }
@media (max-width: 700px) { .immo-ln__modes { grid-template-columns: minmax(0, 1fr); } }
</style>
