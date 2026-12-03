<!-- src/core/views/hr/tabs/personnel/hr.personnel.letter.dialog.vue -->
<!--
    Personalschreiben erstellen — in zwei Schritten:

    1. Vorlage wählen: Suchfeld und Ablagefächer als Filter, jede Vorlage mit
       einem Satz Beschreibung. Wird der Dialog aus einem Schnellknopf der
       Akte geöffnet (Abmahnung, Kündigung …), ist das Fach vorgewählt.
    2. Ausfüllen: links die wenigen Eingabefelder der Vorlage, rechts sofort
       der fertige Text. Stammdaten (Name, Eintritt, Vergütung,
       Kündigungsfrist) sind bereits eingesetzt. „Ablegen und drucken"
       erzeugt das PDF und legt es in die Personalakte.

    Wer am Wortlaut feilen will, schaltet auf „Text bearbeiten" um; dann gilt
    der Text im Editor.
-->
<template>
    <v-dialog
        :model-value="modelValue"
        max-width="1240"
        scrollable
        persistent
        @update:model-value="emit('update:modelValue', $event)"
        @keydown.esc="close"
    >
        <v-card @keydown.ctrl.enter.prevent="save">
            <v-card-title class="hr-letter__title">
                <v-btn
                    v-if="step === 'write' && !preset"
                    icon="mdi-arrow-left"
                    size="x-small"
                    variant="text"
                    :title="t('HrView.personnel.letter.otherTemplate')"
                    @click="backToPick"
                />
                <v-icon v-else class="me-2">mdi-file-document-edit-outline</v-icon>
                <span class="hr-letter__heading">
                    {{ step === 'write' && template ? template.name : t('HrView.personnel.letter.title', { name: employee?.name || '' }) }}
                </span>
                <span v-if="step === 'write'" class="hr-letter__for">{{ t('HrView.personnel.letter.for', { name: employee?.name || '' }) }}</span>
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" @click="close" />
            </v-card-title>
            <v-divider />

            <!-- Schritt 1: Vorlage wählen -->
            <v-card-text v-if="step === 'pick'" class="hr-letter__pick">
                <v-defaults-provider :defaults="fieldDefaults">
                    <v-text-field
                        ref="searchField"
                        v-model="search"
                        :placeholder="t('HrView.personnel.letter.search')"
                        prepend-inner-icon="mdi-magnify"
                        clearable
                        autofocus
                        @keydown.enter.prevent="pickFirst"
                    />
                </v-defaults-provider>
                <v-chip-group v-model="filter" column class="hr-letter__filter">
                    <v-chip
                        v-for="group in groups"
                        :key="group.key"
                        :value="group.key"
                        size="small"
                        filter
                        variant="tonal"
                        :prepend-icon="group.icon"
                    >
                        {{ group.name }}
                    </v-chip>
                </v-chip-group>

                <p v-if="visibleGroups.length === 0" class="hr-letter__hint">{{ t('HrView.personnel.letter.noTemplate') }}</p>
                <div v-for="group in visibleGroups" :key="group.key" class="hr-letter__group">
                    <h4 class="hr-letter__group-title">
                        <v-icon size="small" class="me-1">{{ group.icon }}</v-icon>{{ group.name }}
                    </h4>
                    <div class="hr-letter__cards">
                        <button
                            v-for="tpl in group.templates"
                            :key="templateKey(tpl)"
                            type="button"
                            class="hr-letter__card"
                            :disabled="loading"
                            @click="pick(tpl)"
                        >
                            <span class="hr-letter__card-name">{{ tpl.name }}</span>
                            <span v-if="tpl.description" class="hr-letter__card-text">{{ tpl.description }}</span>
                        </button>
                    </div>
                </div>
            </v-card-text>

            <!-- Schritt 2: Ausfüllen -->
            <v-card-text v-else-if="draft" class="hr-letter__write">
                <div class="hr-letter__form">
                    <v-defaults-provider :defaults="fieldDefaults">
                        <!-- Fehlende Stammdaten gleich hier nachtragen -->
                        <v-alert v-if="draft.address_missing || draft.salutation_missing" type="warning" variant="tonal" density="compact" class="hr-letter__alert">
                            <p class="hr-letter__alert-text">{{ t('HrView.personnel.letter.dataMissing') }}</p>
                            <v-row density="compact">
                                <v-col v-if="draft.salutation_missing" cols="12">
                                    <v-btn-toggle v-model="fix.salutation" density="compact" color="primary" variant="outlined" divided>
                                        <v-btn value="mr" size="small">{{ t('HrView.personnel.questionnaire.options.salutation.mr') }}</v-btn>
                                        <v-btn value="mrs" size="small">{{ t('HrView.personnel.questionnaire.options.salutation.mrs') }}</v-btn>
                                    </v-btn-toggle>
                                </v-col>
                                <template v-if="draft.address_missing">
                                    <v-col cols="12">
                                        <v-text-field v-model="fix.street" :label="t('HrView.personnel.questionnaire.fields.street')" />
                                    </v-col>
                                    <v-col cols="4">
                                        <v-text-field v-model="fix.zipcode" :label="t('HrView.personnel.questionnaire.fields.zipcode')" @blur="fillCity" />
                                    </v-col>
                                    <v-col cols="8">
                                        <v-text-field v-model="fix.city" :label="t('HrView.personnel.questionnaire.fields.city')" />
                                    </v-col>
                                </template>
                            </v-row>
                            <v-btn size="small" color="primary" variant="flat" class="hr-letter__alert-save" :loading="fixing" :disabled="!canFix" @click="saveFix">
                                {{ t('HrView.personnel.letter.saveData') }}
                            </v-btn>
                        </v-alert>

                        <p v-if="draft.fields.length === 0 && mode === 'form'" class="hr-letter__hint">
                            <v-icon size="small" color="success" class="me-1">mdi-check-circle-outline</v-icon>{{ t('HrView.personnel.letter.noFields') }}
                        </p>

                        <fieldset class="hr-letter__fields" :disabled="mode === 'edit'">
                            <template v-for="field in draft.fields" :key="field.key">
                                <div v-if="isActive(field, values)" class="hr-letter__field" :class="{ 'hr-letter__field--sub': field.if }">
                                    <v-checkbox
                                        v-if="field.type === 'checkbox'"
                                        v-model="values[field.key]"
                                        :label="field.label"
                                        color="primary"
                                        density="compact"
                                        hide-details
                                        @update:model-value="touch(field)"
                                    />
                                    <template v-else-if="field.type === 'select' && field.options.length <= 5">
                                        <span class="hr-letter__label">{{ field.label }}</span>
                                        <v-chip-group v-model="values[field.key]" column mandatory selected-class="text-primary" @update:model-value="touch(field)">
                                            <v-chip v-for="option in field.options" :key="option.label" :value="option.label" size="small" filter variant="tonal">
                                                {{ option.label }}
                                            </v-chip>
                                        </v-chip-group>
                                    </template>
                                    <v-select
                                        v-else-if="field.type === 'select'"
                                        v-model="values[field.key]"
                                        :label="fieldLabel(field)"
                                        :items="field.options.map(o => o.label)"
                                        @update:model-value="touch(field)"
                                    />
                                    <v-textarea
                                        v-else-if="field.type === 'textarea'"
                                        v-model="values[field.key]"
                                        :label="fieldLabel(field)"
                                        :hint="field.hint"
                                        :persistent-hint="!!field.hint && !values[field.key]"
                                        rows="3"
                                        auto-grow
                                        @update:model-value="touch(field)"
                                    />
                                    <v-text-field
                                        v-else
                                        v-model="values[field.key]"
                                        :label="fieldLabel(field)"
                                        :type="inputType(field)"
                                        :step="field.type === 'money' ? '0.01' : (field.type === 'number' ? 'any' : undefined)"
                                        :suffix="field.unit"
                                        :hint="fieldHint(field)"
                                        :persistent-hint="!!field.info || !!field.sets"
                                        @update:model-value="touch(field)"
                                    />
                                </div>
                            </template>
                        </fieldset>

                        <p v-if="mode === 'edit'" class="hr-letter__hint">{{ t('HrView.personnel.letter.editHint') }}</p>

                        <v-text-field v-model="date" type="date" :label="t('HrView.personnel.letter.date')" class="hr-letter__date" />

                        <v-expansion-panels variant="accordion" class="hr-letter__more">
                            <v-expansion-panel :title="t('HrView.personnel.letter.more')">
                                <v-expansion-panel-text>
                                    <v-row density="compact">
                                        <v-col cols="12">
                                            <v-text-field v-model="subject" :label="t('HrView.personnel.letter.subject')" />
                                        </v-col>
                                        <v-col cols="12">
                                            <v-text-field v-model="title" :label="t('HrView.personnel.letter.fileTitle')" />
                                        </v-col>
                                        <v-col cols="12">
                                            <v-select v-model="category" :label="t('HrView.personnel.documents.category')" :items="categoryItems" />
                                        </v-col>
                                        <v-col cols="12">
                                            <v-select v-model="signature_mode" :label="t('HrView.personnel.templates.signatureMode')" :items="signatureItems" />
                                        </v-col>
                                        <v-col cols="12">
                                            <v-switch v-model="receipt" :label="t('HrView.personnel.templates.receipt')" color="primary" density="compact" hide-details />
                                        </v-col>
                                    </v-row>
                                </v-expansion-panel-text>
                            </v-expansion-panel>
                        </v-expansion-panels>
                    </v-defaults-provider>
                </div>

                <div class="hr-letter__preview">
                    <div class="hr-letter__preview-bar">
                        <span class="hr-letter__label">{{ mode === 'edit' ? t('HrView.personnel.letter.editing') : t('HrView.personnel.letter.livePreview') }}</span>
                        <v-spacer />
                        <v-btn size="small" variant="text" :prepend-icon="mode === 'edit' ? 'mdi-form-select' : 'mdi-pencil-outline'" @click="toggleMode">
                            {{ mode === 'edit' ? t('HrView.personnel.letter.backToForm') : t('HrView.personnel.letter.editText') }}
                        </v-btn>
                    </div>
                    <HtmlEditorComponent v-if="mode === 'edit'" v-model="edited" :min-height="420" :max-height="0" />
                    <div v-else class="hr-letter__paper">
                        <p class="hr-letter__paper-subject">{{ subject }}</p>
                        <!-- eslint-disable-next-line vue/no-v-html -->
                        <div class="hr-letter__paper-body" v-html="previewHtml" />
                    </div>
                    <p class="hr-letter__legal">{{ t('HrView.personnel.letter.legalHint') }}</p>
                </div>
            </v-card-text>

            <v-card-text v-else class="hr-letter__loading">
                <v-progress-circular indeterminate color="primary" />
            </v-card-text>

            <v-divider />
            <v-card-actions class="hr-letter__actions">
                <template v-if="step === 'write' && draft">
                    <v-chip v-if="open" size="small" color="warning" variant="tonal" prepend-icon="mdi-alert-outline">
                        {{ t('HrView.personnel.letter.openBrackets', open) }}
                    </v-chip>
                    <v-chip v-else size="small" color="success" variant="tonal" prepend-icon="mdi-check">
                        {{ t('HrView.personnel.letter.complete') }}
                    </v-chip>
                </template>
                <v-spacer />
                <v-btn variant="text" @click="close">{{ t('HrView.cancel') }}</v-btn>
                <template v-if="step === 'write'">
                    <v-btn variant="tonal" :disabled="!draft" :loading="previewing" prepend-icon="mdi-eye-outline" @click="preview">
                        {{ t('HrView.personnel.letter.preview') }}
                    </v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!canSave" :loading="saving" prepend-icon="mdi-printer-check" @click="save">
                        {{ t('HrView.personnel.letter.fileAndPrint') }}
                    </v-btn>
                </template>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch, nextTick } from 'vue'
import { useI18n } from 'vue-i18n'
import { hrStore } from '@/core/stores/hr.store.js'
import HtmlEditorComponent from '@/core/components/html.editor.component.vue'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'
import { openBase64Pdf } from '@/core/utils/download.js'
import { initialValues, isActive, fillLetter, openBrackets, appliedData } from './letter.fill.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    employee: { type: Object, default: null },
    templates: { type: Array, default: () => [] },
    categories: { type: Array, default: () => [] },
    // Vorgewähltes Ablagefach (Schnellknopf der Akte)
    category_key: { type: String, default: null },
    // Vorlage ohne Auswahlschritt (Einstellungsassistent)
    preset: { type: Object, default: null },
    // Nach dem Ablegen kein PDF öffnen (der Aufrufer druckt gesammelt)
    quiet: { type: Boolean, default: false },
})
// saved: Dokumentzeile des abgelegten Schreibens; data-changed: Stammdaten wurden ergänzt
const emit = defineEmits(['update:modelValue', 'saved', 'data-changed'])

const { t, te } = useI18n()
const hr = hrStore()

const fieldDefaults = {
    VTextField: { variant: 'outlined', density: 'compact', hideDetails: 'auto' },
    VTextarea: { variant: 'outlined', density: 'compact', hideDetails: 'auto' },
    VSelect: { variant: 'outlined', density: 'compact', hideDetails: 'auto' },
}

// Wartezeit, bevor eine geänderte Angabe (Zugang der Kündigung) die Frist neu berechnen lässt
const CONTEXT_DELAY_MS = 350

const step = ref('pick')
const search = ref('')
const filter = ref(null)
const template = ref(null)
const draft = ref(null)
const values = ref({})
const touched = ref(new Set())
const mode = ref('form')
const edited = ref('')
const subject = ref('')
const title = ref('')
const category = ref('')
const date = ref('')
const signature_mode = ref('letter')
const receipt = ref(false)
const fix = ref({ salutation: null, street: '', zipcode: '', city: '' })
const loading = ref(false)
const previewing = ref(false)
const saving = ref(false)
const fixing = ref(false)
const searchField = ref(null)
let contextTimer = null

function categoryName(key) {
    const i18nKey = 'HrView.personnel.categories.' + key
    if (te(i18nKey)) return t(i18nKey)
    return props.categories.find(c => c.key === key)?.name || key
}

function templateKey(tpl) {
    return tpl.id ? 'id:' + tpl.id : 'key:' + tpl.default_key
}

// Ablagefächer, für die es Vorlagen gibt, in der Reihenfolge der Vorlagen
const groups = computed(() => {
    const list = []
    for (const tpl of props.templates) {
        let group = list.find(g => g.key === tpl.category)
        if (!group) {
            const cat = props.categories.find(c => c.key === tpl.category)
            group = { key: tpl.category, name: categoryName(tpl.category), icon: cat?.icon || 'mdi-file-document-outline', templates: [] }
            list.push(group)
        }
        group.templates.push(tpl)
    }
    return list
})

const visibleGroups = computed(() => {
    const term = (search.value || '').trim().toLowerCase()
    return groups.value
        // Die Suche geht über alle Fächer — wer tippt, will finden, nicht filtern
        .filter(group => term || !filter.value || group.key === filter.value)
        .map(group => ({
            ...group,
            templates: group.templates.filter(tpl => !term
                || [tpl.name, tpl.description, group.name].some(v => String(v || '').toLowerCase().includes(term))),
        }))
        .filter(group => group.templates.length > 0)
})

const categoryItems = computed(() => props.categories.map(c => ({ value: c.key, title: categoryName(c.key) })))
const signatureItems = computed(() => ['letter', 'contract', 'certificate'].map(value => ({ value, title: t('HrView.personnel.templates.signatureModes.' + value) })))

const previewHtml = computed(() => draft.value ? fillLetter(draft.value.body, draft.value.fields, values.value, true) : '')
const finalBody = computed(() => {
    if (!draft.value) return ''
    return mode.value === 'edit' ? edited.value : fillLetter(draft.value.body, draft.value.fields, values.value, false)
})
const open = computed(() => openBrackets(finalBody.value))
const canSave = computed(() => !!draft.value && !!title.value.trim() && !!category.value)
const canFix = computed(() => (!draft.value?.salutation_missing || !!fix.value.salutation)
    && (!draft.value?.address_missing || (!!fix.value.street.trim() && !!fix.value.city.trim())))

const letter = computed(() => ({
    subject: subject.value, body: finalBody.value, date: date.value,
    signature_mode: signature_mode.value, receipt: receipt.value,
}))

function fieldLabel(field) {
    return field.label + (field.required ? ' *' : '')
}

function inputType(field) {
    if (field.type === 'money' || field.type === 'number') return 'number'
    return field.type === 'date' || field.type === 'time' ? field.type : 'text'
}

// Hinweis unter dem Feld: berechnete Frist, Übernahme in die Stammdaten, Ausfüllhilfe
function fieldHint(field) {
    const parts = []
    if (field.info && draft.value?.raw?.[field.info]) {
        parts.push(t('HrView.personnel.letter.info.' + field.info, { text: draft.value.raw[field.info] }))
    }
    if (field.sets) {
        parts.push(t('HrView.personnel.letter.setsHint', { field: t('HrView.personnel.questionnaire.fields.' + field.sets) }))
    }
    if (field.hint) parts.push(field.hint)
    return parts.join(' · ')
}

// Jedes Öffnen beginnt neu — ein halb geschriebenes Schreiben für einen
// anderen Mitarbeiter darf nicht stehen bleiben
watch(() => props.modelValue, isOpen => {
    if (!isOpen) return
    step.value = 'pick'
    search.value = ''
    filter.value = props.category_key
    template.value = null
    draft.value = null
    if (props.preset) pick(props.preset)
})

function receiptDate() {
    const field = draft.value?.fields.find(f => f.context === 'receipt_date')
    const value = field ? values.value[field.key] : ''
    return /^\d{4}-\d{2}-\d{2}$/.test(String(value || '')) ? value : ''
}

async function pick(tpl) {
    if (!tpl || !props.employee) return
    loading.value = true
    template.value = tpl
    step.value = 'write'
    draft.value = null
    try {
        const result = await hr.fetchPersonnelLetterDraft(props.employee.employee_id, tpl)
        draft.value = result
        values.value = initialValues(result.fields)
        touched.value = new Set()
        mode.value = 'form'
        edited.value = ''
        subject.value = result.subject
        title.value = result.title
        category.value = result.category
        date.value = result.date
        signature_mode.value = result.signature_mode
        receipt.value = result.receipt
        fix.value = { salutation: null, street: '', zipcode: '', city: '' }
        focusFirstEmpty()
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
        step.value = props.preset ? step.value : 'pick'
        if (props.preset) emit('update:modelValue', false)
    } finally {
        loading.value = false
    }
}

function pickFirst() {
    const first = visibleGroups.value[0]?.templates[0]
    if (first) pick(first)
}

async function backToPick() {
    if (touched.value.size > 0 || mode.value === 'edit') {
        const answer = await alerts.question(
            t('HrView.personnel.letter.discardConfirm'), template.value?.name || '',
            t('HrView.personnel.discard'), t('HrView.cancel')
        )
        if (!answer?.isConfirmed) return
    }
    step.value = 'pick'
    draft.value = null
    nextTick(() => searchField.value?.focus())
}

// Cursor in das erste leere Eingabefeld — der Benutzer tippt sofort los
function focusFirstEmpty() {
    nextTick(() => {
        const inputs = document.querySelectorAll('.hr-letter__fields input:not([type=checkbox]), .hr-letter__fields textarea')
        const empty = Array.from(inputs).find(el => !el.value && el.offsetParent !== null)
        empty?.focus()
    })
}

function touch(field) {
    touched.value.add(field.key)
    if (field.context) {
        clearTimeout(contextTimer)
        contextTimer = setTimeout(refreshDefaults, CONTEXT_DELAY_MS)
    }
}

// Vorgaben neu holen (Kündigungsfrist hängt vom Zugang ab, Anschrift wurde
// nachgetragen); was der Benutzer selbst eingegeben hat, bleibt stehen
async function refreshDefaults() {
    if (!draft.value || !template.value) return
    try {
        const result = await hr.fetchPersonnelLetterDraft(props.employee.employee_id, template.value, receiptDate())
        const fresh = initialValues(result.fields)
        for (const field of result.fields) {
            if (!touched.value.has(field.key)) values.value[field.key] = fresh[field.key]
        }
        draft.value = result
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    }
}

async function fillCity() {
    const zipcode = (fix.value.zipcode || '').trim()
    if (zipcode.length < 4 || fix.value.city) return
    const cities = await hr.lookupZipcode(zipcode).catch(() => [])
    if (cities.length === 1 && !fix.value.city) fix.value.city = cities[0]
}

async function saveFix() {
    fixing.value = true
    try {
        const data = {}
        if (draft.value.salutation_missing) data.salutation = fix.value.salutation
        if (draft.value.address_missing) {
            data.street = fix.value.street.trim()
            data.zipcode = fix.value.zipcode.trim()
            data.city = fix.value.city.trim()
        }
        await hr.savePersonnelData(props.employee.employee_id, data)
        emit('data-changed')
        await refreshDefaults()
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        fixing.value = false
    }
}

async function toggleMode() {
    if (mode.value === 'form') {
        edited.value = fillLetter(draft.value.body, draft.value.fields, values.value, false)
        mode.value = 'edit'
        return
    }
    const answer = await alerts.question(
        t('HrView.personnel.letter.backToFormConfirm'), t('HrView.personnel.letter.backToForm'),
        t('HrView.personnel.discard'), t('HrView.cancel')
    )
    if (answer?.isConfirmed) mode.value = 'form'
}

async function preview() {
    previewing.value = true
    try {
        const result = await hr.fetchPersonnelLetterPdf(props.employee.employee_id, letter.value)
        openBase64Pdf(result.pdf, result.filename)
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        previewing.value = false
    }
}

async function save() {
    if (step.value !== 'write' || !canSave.value || saving.value) return
    if (open.value) {
        const answer = await alerts.question(
            t('HrView.personnel.letter.openBracketsConfirm', open.value),
            t('HrView.personnel.letter.fileAndPrint'),
            t('HrView.personnel.letter.fileAnyway'),
            t('HrView.cancel')
        )
        if (!answer?.isConfirmed) return
    }
    saving.value = true
    try {
        const apply = appliedData(draft.value.fields, values.value)
        const result = await hr.savePersonnelLetter(props.employee.employee_id, category.value, title.value.trim(), letter.value, apply)
        if (!props.quiet) openBase64Pdf(result.pdf, result.filename)
        toasts.success(t('HrView.personnel.letter.filed'))
        emit('saved', result.document)
        emit('update:modelValue', false)
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        saving.value = false
    }
}

function close() {
    emit('update:modelValue', false)
}
</script>

<style scoped>
.hr-letter__title {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.hr-letter__heading {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

.hr-letter__for {
    margin-left: var(--oserp-gap-sm);
    font-size: 0.875rem;
    font-weight: 400;
    color: var(--oserp-text-muted);
    white-space: nowrap;
}

.hr-letter__pick {
    min-height: 60vh;
}

.hr-letter__filter {
    margin: var(--oserp-gap-sm) 0;
}

.hr-letter__group {
    margin-bottom: var(--oserp-gap-lg);
}

.hr-letter__group-title {
    display: flex;
    align-items: center;
    margin: 0 0 var(--oserp-gap-sm);
    font-size: 0.875rem;
    font-weight: 600;
    color: var(--oserp-text-muted);
}

.hr-letter__cards {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
    gap: var(--oserp-gap-sm);
}

.hr-letter__card {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    text-align: left;
    background: var(--oserp-surface);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    cursor: pointer;
    transition: border-color 0.15s, background-color 0.15s;
}

.hr-letter__card:hover,
.hr-letter__card:focus-visible {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-faint);
    outline: none;
}

.hr-letter__card-name {
    font-weight: 600;
}

.hr-letter__card-text {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.hr-letter__write {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-lg);
    align-items: flex-start;
}

.hr-letter__form {
    flex: 1 1 340px;
    max-width: 440px;
    min-width: 0;
    /* Platz für die Beschriftung des ersten Felds, die auf dem Rahmen sitzt */
    padding-top: var(--oserp-gap-xs);
}

.hr-letter__preview {
    flex: 2 1 480px;
    min-width: 0;
    position: sticky;
    top: 0;
}

.hr-letter__fields {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
    margin: 0;
    padding: 0;
    border: 0;
    min-width: 0;
}

.hr-letter__fields:disabled {
    opacity: 0.55;
}

.hr-letter__field--sub {
    margin-left: var(--oserp-gap-lg);
}

.hr-letter__label {
    font-size: 0.8125rem;
    font-weight: 600;
    color: var(--oserp-text-muted);
}

.hr-letter__date {
    margin-top: var(--oserp-gap);
}

.hr-letter__more {
    margin-top: var(--oserp-gap);
}

.hr-letter__alert {
    margin-bottom: var(--oserp-gap);
}

.hr-letter__alert-text {
    margin: 0 0 var(--oserp-gap-sm);
    font-size: 0.875rem;
}

.hr-letter__alert-save {
    margin-top: var(--oserp-gap-sm);
}

.hr-letter__hint,
.hr-letter__legal {
    margin: var(--oserp-gap-sm) 0;
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.hr-letter__preview-bar {
    display: flex;
    align-items: center;
    margin-bottom: var(--oserp-gap-xs);
}

.hr-letter__paper {
    max-height: 62vh;
    overflow-y: auto;
    padding: var(--oserp-gap-xl);
    background: var(--oserp-paper);
    color: var(--oserp-paper-ink);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    font-size: 0.9375rem;
    line-height: 1.55;
}

.hr-letter__paper-subject {
    margin: 0 0 var(--oserp-gap);
    font-size: 1.0625rem;
    font-weight: 700;
}

.hr-letter__paper-body :deep(p) {
    margin: 0 0 var(--oserp-gap-sm);
}

/* Eingesetzte Angaben dezent, offene Stellen deutlich */
.hr-letter__paper-body :deep(.hr-fill) {
    background: var(--oserp-primary-faint);
    border-radius: var(--oserp-radius-sm);
    padding: 0 2px;
}

.hr-letter__paper-body :deep(.hr-fill--open) {
    background: rgb(var(--v-theme-warning), 0.3);
    color: inherit;
    font-style: italic;
}

.hr-letter__loading {
    display: flex;
    justify-content: center;
    padding: var(--oserp-gap-xl);
}

.hr-letter__actions {
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}
</style>
