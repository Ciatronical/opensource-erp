<!-- src/features/immo/components/documents/immo-template-admin.vue -->
<!--
    Vorlagen und Textbausteine verwalten. Jede Änderung legt eine neue Fassung an (die alte endet am Vortag);
    danach beginnt die rechtliche Prüfung von vorn. Zu sehen ist, wer wann geprüft hat. Nicht geprüfte Vorlagen
    lassen sich nutzen, werden aber so gekennzeichnet. Vorschau mit echten Daten eines Vertrags.
-->
<template>
    <div class="immo-ta">
        <div class="immo-ta__bar">
            <v-btn-toggle v-model="kind" density="compact" variant="outlined" divided mandatory>
                <v-btn value="">{{ t('immo.documents.letter.dir_all') }}</v-btn>
                <v-btn value="letter">{{ t('immo.documents.tpl.kind_letter') }}</v-btn>
                <v-btn value="text_block">{{ t('immo.documents.tpl.kind_block') }}</v-btn>
            </v-btn-toggle>
            <v-spacer />
            <v-btn v-if="can_manage" variant="tonal" size="small" prepend-icon="mdi-plus" @click="open_edit(null)">{{ t('immo.documents.tpl.new') }}</v-btn>
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">{{ store.errorText(error) }}</v-alert>
        <ul v-else class="immo-ta__list">
            <li v-for="x in shown" :key="x.id" class="immo-ta__item">
                <div class="immo-ta__main">
                    <strong>{{ x.name }}</strong>
                    <span class="immo-ta__meta">
                        {{ x.code }}
                        <template v-if="x.letter_type_code"> · {{ catLabel('letter_types_immo', x.letter_type_code, x.letter_type_code) }}</template>
                        · {{ x.owner_id ? t('immo.documents.tpl.own') : t('immo.documents.tpl.system') }}
                        · {{ t('immo.documents.tpl.valid_from', { date: formatDate(x.valid_from) }) }}
                    </span>
                </div>
                <v-chip size="x-small" variant="tonal" :color="x.is_reviewed ? 'success' : 'warning'" :prepend-icon="x.is_reviewed ? 'mdi-check-decagram-outline' : 'mdi-alert-outline'">
                    {{ x.is_reviewed ? t('immo.documents.tpl.reviewed', { date: formatDate(x.reviewed_on) }) : t('immo.documents.tpl.unreviewed') }}
                </v-chip>
                <div class="immo-ta__actions">
                    <v-btn v-if="x.template_kind_code !== 'text_block'" size="x-small" variant="text" prepend-icon="mdi-eye-outline" @click="open_preview(x)">{{ t('immo.documents.letter.preview') }}</v-btn>
                    <v-btn v-if="can_manage" size="x-small" variant="text" prepend-icon="mdi-pencil-outline" @click="open_edit(x)">{{ t('immo.edit') }}</v-btn>
                    <v-btn v-if="can_manage && !x.is_reviewed" size="x-small" variant="tonal" prepend-icon="mdi-check-decagram-outline" @click="open_review(x)">{{ t('immo.documents.tpl.mark_reviewed') }}</v-btn>
                </div>
            </li>
            <li v-if="!shown.length" class="immo-ta__empty">{{ t('immo.documents.tpl.empty') }}</li>
        </ul>

        <v-dialog v-model="edit_open" max-width="760" scrollable :fullscreen="display.smAndDown.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ edit.id ? t('immo.documents.tpl.edit_title') : t('immo.documents.tpl.new') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="edit_open = false" /></v-card-title>
                <v-card-text>
                    <v-alert v-if="edit.id" type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.documents.tpl.new_version_hint') }}</v-alert>
                    <v-row density="compact">
                        <v-col cols="12" sm="6"><v-text-field v-model="edit.code" :label="t('immo.documents.tpl.code')" :disabled="!!edit.id" :error-messages="errors.code" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="edit.name" :label="t('immo.documents.tpl.name')" :error-messages="errors.name" /></v-col>
                        <v-col cols="12" sm="6"><v-select v-model="edit.template_kind_code" :items="kind_items" item-title="title" item-value="value" :label="t('immo.documents.tpl.kind')" :disabled="!!edit.id" /></v-col>
                        <v-col cols="12" sm="6"><v-autocomplete v-model="edit.letter_type_code" :items="type_items" item-title="title" item-value="value" :label="t('immo.documents.tpl.letter_type')" clearable /></v-col>
                        <v-col cols="12"><v-text-field v-model="edit.subject" :label="t('immo.documents.letter.subject')" /></v-col>
                        <v-col cols="12">
                            <v-textarea v-model="edit.body" :label="t('immo.documents.letter.body')" rows="10" auto-grow :error-messages="errors.body" />
                            <v-menu>
                                <template #activator="{ props: mp }"><v-btn v-bind="mp" size="small" variant="tonal" prepend-icon="mdi-code-braces">{{ t('immo.documents.tpl.insert') }}</v-btn></template>
                                <v-list density="compact" max-height="320">
                                    <v-list-item v-for="p in placeholder_list" :key="p.code" :title="p.name" :subtitle="p.code" @click="insert(p.code)" />
                                </v-list>
                            </v-menu>
                        </v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="edit.legal_basis" :label="t('immo.documents.tpl.legal_basis')" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="edit.note" :label="t('immo.documents.tpl.note')" /></v-col>
                    </v-row>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="edit_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" :disabled="!edit.code || !edit.name || !edit.body" @click="save">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="review_open" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.documents.tpl.mark_reviewed') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="review_open = false" /></v-card-title>
                <v-card-text>
                    <p>{{ t('immo.documents.tpl.review_hint') }}</p>
                    <v-text-field v-model="reviewer" :label="t('immo.documents.tpl.reviewer')" autofocus />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="review_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" :disabled="reviewer.length < 3" @click="review">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="preview_open" max-width="720" scrollable>
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.documents.letter.preview') }}: {{ preview_tpl?.name }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="preview_open = false" /></v-card-title>
                <v-card-text>
                    <immo-link-picker v-model="preview_target" :only_types="['contract']" />
                    <v-progress-linear v-if="preview_loading" indeterminate />
                    <immo-letter-text v-if="preview" :html="preview.body" :subject="preview.subject" :labels="placeholder_names" class="mt-3" />
                    <p v-if="preview?.unresolved?.length" class="immo-ta__meta mt-2">{{ t('immo.documents.tpl.unresolved', { n: preview.unresolved.length }) }}</p>
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="preview_open = false">{{ t('immo.close') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoLinkPicker from './immo-link-picker.vue'
import ImmoLetterText from './immo-letter-text.vue'
import { letterPlainText, letterToHtml } from './documents.lib.js'

const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const templates = ref([])
const loading = ref(false)
const error = ref(null)
const kind = ref('')
const busy = ref(false)
const edit_open = ref(false)
const review_open = ref(false)
const preview_open = ref(false)
const reviewer = ref('')
const review_tpl = ref(null)
const preview_tpl = ref(null)
const preview = ref(null)
const preview_loading = ref(false)
const preview_target = ref([])
const placeholder_list = ref([])
const types = ref([])
const errors = reactive({})
const edit = reactive({ id: null, code: '', name: '', template_kind_code: 'letter', letter_type_code: null, subject: '', body: '', legal_basis: '', note: '', owner_id: null })

const can_manage = computed(() => store.can('templates.manage'))
const shown = computed(() => templates.value.filter(x => !kind.value || x.template_kind_code === kind.value || (kind.value === 'letter' && x.template_kind_code === 'attachment_sheet')))
const placeholder_names = computed(() => Object.fromEntries(placeholder_list.value.map(p => [p.code, p.name])))
const kind_items = computed(() => [{ value: 'letter', title: t('immo.documents.tpl.kind_letter') }, { value: 'text_block', title: t('immo.documents.tpl.kind_block') }])
const type_items = computed(() => types.value.map(x => ({ value: x.code, title: catLabel('letter_types_immo', x.code, x.name) })))

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('immoTemplatesList', {})
        templates.value = res.templates || []
    } catch (e) { error.value = e } finally { loading.value = false }
}

async function loadAux() {
    try {
        const [ph, lt] = await store.immoBatch([
            { fn: 'entityList', payload: { entity: 'placeholder_catalog_immo', limit: 300, columns: ['code', 'name'] } },
            { fn: 'entityList', payload: { entity: 'letter_types_immo', limit: 200, columns: ['code', 'name', 'active'] } },
        ])
        placeholder_list.value = (ph.rows || []).map(r => ({ code: r.key, name: r.label }))
        types.value = (lt.rows || []).filter(r => r.values.active !== false).map(r => ({ code: r.key, name: r.label }))
    } catch { /* Einfügehilfe bleibt leer */ }
}

async function open_edit(x) {
    for (const k of Object.keys(errors)) delete errors[k]
    if (!x) {
        Object.assign(edit, { id: null, code: '', name: '', template_kind_code: 'letter', letter_type_code: null, subject: '', body: '', legal_basis: '', note: '', owner_id: store.owner_id || null })
        edit_open.value = true
        return
    }
    try {
        const res = await store.immoCall('entityGet', { entity: 'letter_templates_immo', id: x.id })
        const v = res.values || {}
        Object.assign(edit, { id: x.id, code: v.code, name: v.name, template_kind_code: v.template_kind_code, letter_type_code: v.letter_type_code, subject: v.subject || '', body: letterPlainText(v.body || ''), legal_basis: v.legal_basis || '', note: v.note || '', owner_id: v.owner_id })
        edit_open.value = true
    } catch (e) { store.showError(e) }
}

function insert(code) { edit.body = `${edit.body}${edit.body && !edit.body.endsWith(' ') ? ' ' : ''}<%${code}%>` }

async function save() {
    busy.value = true
    try {
        const p = { name: edit.name, subject: edit.subject || null, body: letterToHtml(edit.body), legal_basis: edit.legal_basis || null, note: edit.note || null, letter_type_code: edit.letter_type_code || null }
        if (edit.id) p.id = edit.id
        else Object.assign(p, { code: edit.code, template_kind_code: edit.template_kind_code, ...(edit.owner_id ? { owner_id: edit.owner_id } : {}) })
        await store.immoCall('immoTemplatesSave', p)
        toast.success(t('immo.saved'))
        edit_open.value = false
        await load()
    } catch (e) {
        Object.assign(errors, store.fieldErrors(e))
        store.showError(e)
    } finally { busy.value = false }
}

function open_review(x) { review_tpl.value = x; reviewer.value = ''; review_open.value = true }
async function review() {
    busy.value = true
    try {
        await store.immoCall('immoTemplatesReview', { template_id: review_tpl.value.id, reviewed_by: reviewer.value })
        review_open.value = false
        toast.success(t('immo.saved'))
        await load()
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function run_preview() {
    if (!preview_tpl.value) return
    preview_loading.value = true
    try {
        const entity = {}
        for (const l of preview_target.value.slice(-1)) entity[`${l.entity_type}_id`] = l.entity_id
        preview.value = await store.immoCall('immoTemplatesPreview', { template_id: preview_tpl.value.id, entity })
    } catch (e) { preview.value = null; store.showError(e) } finally { preview_loading.value = false }
}
function open_preview(x) { preview_tpl.value = x; preview.value = null; preview_target.value = []; preview_open.value = true; run_preview() }
watch(preview_target, run_preview)

onMounted(() => { load(); loadAux() })
</script>

<style scoped>
.immo-ta__bar { display: flex; align-items: center; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap-sm); }
.immo-ta__list { list-style: none; margin: 0; padding: 0; }
.immo-ta__item { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) 0; border-bottom: 1px solid var(--oserp-border-soft); }
.immo-ta__main { display: flex; flex-direction: column; flex: 1 1 14rem; min-width: 0; }
.immo-ta__meta, .immo-ta__empty { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-ta__actions { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); }
</style>
