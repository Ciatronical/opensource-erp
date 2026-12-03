<!-- src/core/views/hr/tabs/personnel/hr.personnel.templates.dialog.vue -->
<!--
    Vorlagen für Personalschreiben pflegen.

    Eine Vorlage besteht aus
    - dem Text mit Bausteinen: Stammdaten (Anrede, Name, Eintrittsdatum,
      Vergütung …) setzt das Programm beim Erstellen eines Schreibens ein;
    - Eingabefeldern: was bei jedem Schreiben neu gefragt wird (Datum des
      Vorfalls, Beendigungsdatum, Betrag …). Ein Eingabefeld steht ebenfalls
      als Baustein im Text.

    Mitgelieferte Vorlagen lassen sich anpassen — das Original bleibt erhalten
    und kommt mit „Original wiederherstellen" zurück. Eigene Vorlagen kommen
    dazu, am schnellsten als Kopie einer vorhandenen.
-->
<template>
    <v-dialog :model-value="modelValue" max-width="1240" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="hr-templates__title">
                <v-icon class="me-2">mdi-file-cog-outline</v-icon>
                {{ t('HrView.personnel.templates.title') }}
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" @click="emit('update:modelValue', false)" />
            </v-card-title>
            <v-divider />
            <v-card-text class="hr-templates__body">
                <div class="hr-templates__list">
                    <v-btn variant="tonal" prepend-icon="mdi-plus" class="hr-templates__new" @click="create">
                        {{ t('HrView.personnel.templates.new') }}
                    </v-btn>
                    <v-list density="compact" nav>
                        <template v-for="group in groups" :key="group.key">
                            <v-list-subheader>{{ group.name }}</v-list-subheader>
                            <v-list-item
                                v-for="tpl in group.templates"
                                :key="itemKey(tpl)"
                                :active="itemKey(tpl) === itemKey(current)"
                                color="primary"
                                :title="tpl.name"
                                :subtitle="origin(tpl)"
                                @click="select(tpl)"
                            />
                        </template>
                    </v-list>
                </div>

                <div v-if="current" class="hr-templates__editor">
                    <v-defaults-provider :defaults="fieldDefaults">
                        <v-row density="compact">
                            <v-col cols="12" sm="6">
                                <v-text-field v-model="current.name" :label="t('HrView.personnel.templates.name')" />
                            </v-col>
                            <v-col cols="12" sm="6">
                                <v-select v-model="current.category" :label="t('HrView.personnel.templates.category')" :items="categoryItems" />
                            </v-col>
                            <v-col cols="12">
                                <v-text-field v-model="current.description" :label="t('HrView.personnel.templates.description')" />
                            </v-col>
                            <v-col cols="12">
                                <v-text-field v-model="current.subject" :label="t('HrView.personnel.letter.subject')" />
                            </v-col>
                        </v-row>

                        <HtmlEditorComponent ref="bodyEditor" v-model="current.body" :min-height="300" :max-height="0" class="hr-templates__html" />

                        <!-- Bausteine: Klick fügt den Baustein an der Cursorstelle ein -->
                        <div class="hr-templates__placeholders">
                            <span class="hr-templates__hint">
                                <v-icon size="14" class="me-1">mdi-form-textbox</v-icon>{{ t('HrView.personnel.templates.fieldPlaceholders') }}
                            </span>
                            <v-chip
                                v-for="field in current.fields"
                                :key="'f-' + field.key"
                                size="small"
                                variant="flat"
                                color="primary"
                                @mousedown.prevent
                                @click="bodyEditor?.insertPlaceholder(field.key, field.label)"
                            >
                                {{ field.label || field.key }}
                            </v-chip>
                            <span v-if="current.fields.length === 0" class="hr-templates__hint">{{ t('HrView.personnel.templates.noFields') }}</span>
                        </div>
                        <div class="hr-templates__placeholders">
                            <span class="hr-templates__hint">
                                <v-icon size="14" class="me-1">mdi-puzzle-outline</v-icon>{{ t('HrView.personnel.templates.placeholders') }}
                            </span>
                            <v-chip
                                v-for="key in placeholder_keys"
                                :key="key"
                                size="small"
                                variant="tonal"
                                color="primary"
                                @mousedown.prevent
                                @click="bodyEditor?.insertPlaceholder(key, placeholderLabel(key))"
                            >
                                {{ placeholderLabel(key) }}
                            </v-chip>
                        </div>

                        <!-- Eingabefelder -->
                        <div class="hr-templates__fields-head">
                            <h4 class="hr-templates__heading">{{ t('HrView.personnel.templates.fields') }}</h4>
                            <span class="hr-templates__hint">{{ t('HrView.personnel.templates.fieldsHint') }}</span>
                            <v-spacer />
                            <v-btn size="small" variant="tonal" prepend-icon="mdi-plus" @click="addField">
                                {{ t('HrView.personnel.templates.addField') }}
                            </v-btn>
                        </div>
                        <v-expansion-panels v-model="openField" variant="accordion" class="hr-templates__fields">
                            <v-expansion-panel v-for="(field, index) in current.fields" :key="index">
                                <v-expansion-panel-title>
                                    <v-icon size="small" class="me-2">{{ typeIcon(field.type) }}</v-icon>
                                    {{ field.label || t('HrView.personnel.templates.unnamedField') }}
                                    <span class="hr-templates__field-type">{{ t('HrView.personnel.templates.fieldTypes.' + field.type) }}{{ field.required ? ' · ' + t('HrView.personnel.templates.required') : '' }}</span>
                                </v-expansion-panel-title>
                                <v-expansion-panel-text>
                                    <v-row density="compact">
                                        <v-col cols="12" sm="5">
                                            <v-text-field v-model="field.label" :label="t('HrView.personnel.templates.fieldLabel')" @blur="ensureKey(field)" />
                                        </v-col>
                                        <v-col cols="7" sm="4">
                                            <v-select v-model="field.type" :label="t('HrView.personnel.templates.fieldType')" :items="typeItems" />
                                        </v-col>
                                        <v-col cols="5" sm="3">
                                            <v-checkbox v-model="field.required" :label="t('HrView.personnel.templates.required')" :disabled="field.type === 'checkbox'" color="primary" density="compact" hide-details />
                                        </v-col>
                                        <v-col v-if="field.type !== 'checkbox' && field.type !== 'select'" cols="12" sm="5">
                                            <v-combobox
                                                v-model="field.default"
                                                :label="t('HrView.personnel.templates.fieldDefault')"
                                                :items="defaultItems"
                                                :hint="t('HrView.personnel.templates.fieldDefaultHint')"
                                                variant="outlined"
                                                density="compact"
                                                hide-details="auto"
                                                clearable
                                            />
                                        </v-col>
                                        <v-col v-if="field.type !== 'checkbox'" cols="12" :sm="field.type === 'select' ? 12 : 7">
                                            <v-text-field v-model="field.hint" :label="t('HrView.personnel.templates.fieldHint')" />
                                        </v-col>
                                        <v-col v-if="field.type === 'select'" cols="12">
                                            <v-textarea
                                                :model-value="optionsText(field)"
                                                :label="t('HrView.personnel.templates.fieldOptions')"
                                                :hint="t('HrView.personnel.templates.fieldOptionsHint')"
                                                persistent-hint
                                                rows="3"
                                                auto-grow
                                                @update:model-value="setOptions(field, $event)"
                                            />
                                        </v-col>
                                        <v-col v-if="field.type === 'checkbox'" cols="12">
                                            <v-textarea
                                                :model-value="toBraces(field.text)"
                                                :label="t('HrView.personnel.templates.fieldText')"
                                                :hint="t('HrView.personnel.templates.fieldTextHint')"
                                                persistent-hint
                                                rows="3"
                                                auto-grow
                                                @update:model-value="field.text = toParagraph($event)"
                                            />
                                        </v-col>
                                        <v-col v-if="field.type === 'checkbox'" cols="12" sm="6">
                                            <v-checkbox v-model="field.default" :label="t('HrView.personnel.templates.checkedByDefault')" color="primary" density="compact" hide-details />
                                        </v-col>
                                        <v-col v-if="field.type !== 'checkbox'" cols="12" sm="6">
                                            <v-select
                                                v-model="field.if"
                                                :label="t('HrView.personnel.templates.fieldIf')"
                                                :items="checkboxItems(field)"
                                                clearable
                                            />
                                        </v-col>
                                        <v-col cols="12" class="hr-templates__field-actions">
                                            <v-btn size="small" variant="text" prepend-icon="mdi-arrow-up" :disabled="index === 0" @click="moveField(index, -1)">
                                                {{ t('HrView.personnel.templates.moveUp') }}
                                            </v-btn>
                                            <v-btn size="small" variant="text" color="error" prepend-icon="mdi-delete-outline" @click="removeField(index)">
                                                {{ t('HrView.personnel.templates.removeField') }}
                                            </v-btn>
                                        </v-col>
                                    </v-row>
                                </v-expansion-panel-text>
                            </v-expansion-panel>
                        </v-expansion-panels>

                        <v-row density="compact" class="hr-templates__options">
                            <v-col cols="12" sm="6">
                                <v-select v-model="current.signature_mode" :label="t('HrView.personnel.templates.signatureMode')" :items="signatureItems" />
                            </v-col>
                            <v-col cols="12" sm="6">
                                <v-switch v-model="current.receipt" :label="t('HrView.personnel.templates.receipt')" color="primary" density="compact" hide-details />
                            </v-col>
                            <v-col cols="12" sm="6">
                                <v-switch v-model="current.hiring" :label="t('HrView.personnel.templates.hiring')" color="primary" density="compact" hide-details />
                            </v-col>
                        </v-row>
                    </v-defaults-provider>
                </div>
                <div v-else class="hr-templates__editor hr-templates__hint">
                    {{ t('HrView.personnel.templates.selectHint') }}
                </div>
            </v-card-text>
            <v-divider />
            <v-card-actions class="hr-templates__actions">
                <v-btn
                    v-if="current?.id"
                    color="error"
                    variant="text"
                    :prepend-icon="current.default_key ? 'mdi-restore' : 'mdi-delete-outline'"
                    @click="remove"
                >
                    {{ current.default_key ? t('HrView.personnel.templates.restore') : t('HrView.personnel.templates.delete') }}
                </v-btn>
                <v-btn v-if="current && (current.id || current.default_key)" variant="text" prepend-icon="mdi-content-copy" @click="duplicate">
                    {{ t('HrView.personnel.templates.duplicate') }}
                </v-btn>
                <v-spacer />
                <v-btn variant="text" @click="emit('update:modelValue', false)">{{ t('HrView.personnel.templates.close') }}</v-btn>
                <v-btn color="primary" variant="flat" :disabled="!canSave" :loading="saving" prepend-icon="mdi-content-save-outline" @click="save">
                    {{ t('HrView.save') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { hrStore } from '@/core/stores/hr.store.js'
import HtmlEditorComponent from '@/core/components/html.editor.component.vue'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    templates: { type: Array, default: () => [] },
    categories: { type: Array, default: () => [] },
})
// changed: Vorlagen wurden gespeichert oder gelöscht (Eltern laden neu)
const emit = defineEmits(['update:modelValue', 'changed'])

const { t, te } = useI18n()
const hr = hrStore()

const fieldDefaults = {
    VTextField: { variant: 'outlined', density: 'compact', hideDetails: 'auto' },
    VTextarea: { variant: 'outlined', density: 'compact', hideDetails: 'auto' },
    VSelect: { variant: 'outlined', density: 'compact', hideDetails: 'auto' },
}

// Feldtypen eines Eingabefelds mit ihrem Symbol
const FIELD_TYPES = {
    text: 'mdi-form-textbox', textarea: 'mdi-text-long', date: 'mdi-calendar', time: 'mdi-clock-outline',
    number: 'mdi-numeric', money: 'mdi-currency-eur', select: 'mdi-format-list-bulleted', checkbox: 'mdi-checkbox-marked-outline',
}
// Vorgaben, die auf Stammdaten verweisen ("=schlüssel", siehe raw in hrLetterValues)
const DEFAULT_SOURCES = ['today', 'entry_date', 'exit_date', 'probation_end', 'limited_until', 'notice_end', 'job_title',
    'weekly_hours', 'work_days', 'vacation_days', 'vacation_total', 'vacation_taken', 'vacation_remaining',
    'probation_months', 'brutto', 'hourly_wage', 'company_city', 'signer_name', 'year']

const current = ref(null)
const saving = ref(false)
const bodyEditor = ref(null)
const openField = ref(null)
// Bausteine, die das Backend mit Stammdaten füllt (Schlüssel aus hrLetterValues)
const placeholder_keys = ref([])

function categoryName(key) {
    const i18nKey = 'HrView.personnel.categories.' + key
    if (te(i18nKey)) return t(i18nKey)
    return props.categories.find(c => c.key === key)?.name || key
}

function placeholderLabel(key) {
    const i18nKey = 'HrView.personnel.placeholders.' + key
    return te(i18nKey) ? t(i18nKey) : key
}

const categoryItems = computed(() => props.categories.map(c => ({ value: c.key, title: categoryName(c.key) })))
const signatureItems = computed(() => ['letter', 'contract', 'certificate'].map(value => ({ value, title: t('HrView.personnel.templates.signatureModes.' + value) })))
const typeItems = computed(() => Object.keys(FIELD_TYPES).map(value => ({ value, title: t('HrView.personnel.templates.fieldTypes.' + value) })))
const defaultItems = computed(() => DEFAULT_SOURCES.map(key => ({ value: '=' + key, title: '=' + key + ' (' + (te('HrView.personnel.placeholders.' + key) ? t('HrView.personnel.placeholders.' + key) : t('HrView.personnel.templates.defaultSources.' + key)) + ')' })))

const groups = computed(() => {
    const list = []
    for (const tpl of props.templates) {
        let group = list.find(g => g.key === tpl.category)
        if (!group) {
            group = { key: tpl.category, name: categoryName(tpl.category), templates: [] }
            list.push(group)
        }
        group.templates.push(tpl)
    }
    return list
})

const canSave = computed(() => !!current.value && !!String(current.value.name || '').trim() && !!current.value.category)

function typeIcon(type) {
    return FIELD_TYPES[type] || FIELD_TYPES.text
}

function itemKey(tpl) {
    if (!tpl) return ''
    return tpl.id ? 'id:' + tpl.id : 'key:' + (tpl.default_key || 'new')
}

// Herkunft: mitgeliefert, angepasst (Firmenfassung einer mitgelieferten) oder eigene
function origin(tpl) {
    if (!tpl.id) return t('HrView.personnel.templates.originDefault')
    return tpl.default_key ? t('HrView.personnel.templates.originCustomized') : t('HrView.personnel.templates.originOwn')
}

function select(tpl) {
    current.value = {
        ...tpl, receipt: !!tpl.receipt, hiring: !!tpl.hiring,
        fields: JSON.parse(JSON.stringify(tpl.fields || [])),
    }
    openField.value = null
}

function create() {
    current.value = {
        id: null, default_key: null, name: '', description: '', category: props.categories[0]?.key || '',
        subject: '', body: '', signature_mode: 'letter', receipt: false, hiring: false, employment_types: '', fields: [],
    }
    openField.value = null
}

// Kopie als eigene Vorlage — der schnellste Weg zu einer neuen
function duplicate() {
    current.value = {
        ...current.value, id: null, default_key: null,
        name: t('HrView.personnel.templates.copyOf', { name: current.value.name }),
        fields: JSON.parse(JSON.stringify(current.value.fields)),
    }
    toasts.info(t('HrView.personnel.templates.duplicated'))
}

// ── Eingabefelder ──

function addField() {
    current.value.fields.push({ key: '', label: '', type: 'text', required: false })
    openField.value = current.value.fields.length - 1
}

function removeField(index) {
    current.value.fields.splice(index, 1)
    openField.value = null
}

function moveField(index, offset) {
    const fields = current.value.fields
    const [field] = fields.splice(index, 1)
    fields.splice(index + offset, 0, field)
    openField.value = index + offset
}

// Schlüssel aus der Bezeichnung ableiten (einmalig — der Baustein im Text trägt ihn)
function ensureKey(field) {
    if (field.key || !field.label) return
    const base = field.label.toLowerCase()
        .replace(/ä/g, 'ae').replace(/ö/g, 'oe').replace(/ü/g, 'ue').replace(/ß/g, 'ss')
        .replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '') || 'feld'
    let key = 'x_' + base
    for (let n = 2; current.value.fields.some(f => f.key === key) || placeholder_keys.value.includes(key); n++) key = 'x_' + base + '_' + n
    field.key = key
}

function checkboxItems(field) {
    return current.value.fields.filter(f => f.type === 'checkbox' && f !== field && f.key).map(f => ({ value: f.key, title: f.label }))
}

// Bausteine im Text eines Felds: gespeichert als <span data-placeholder>, im
// Eingabefeld lesbar als {{schlüssel}}
function toBraces(html) {
    return String(html || '')
        .replace(/<span[^>]*data-placeholder="([^"]*)"[^>]*>.*?<\/span>/gs, '{{$1}}')
        .replace(/<\/p>\s*<p>/g, '\n').replace(/<\/?p>/g, '').replace(/<br\s*\/?>/g, '\n')
}

function toSpans(text) {
    return String(text || '').replace(/\{\{\s*([a-z0-9_]+)\s*\}\}/g, (match, key) => {
        const field = current.value.fields.find(f => f.key === key)
        const label = field ? field.label : placeholderLabel(key)
        return '<span data-placeholder="' + key + '">' + label + '</span>'
    })
}

function toParagraph(text) {
    const trimmed = String(text || '').trim()
    return trimmed ? '<p>' + toSpans(trimmed).replace(/\n+/g, '</p><p>') + '</p>' : ''
}

// Auswahl: je Zeile „Bezeichnung | Text"; ohne Text wird die Bezeichnung eingesetzt
function optionsText(field) {
    return (field.options || []).map(o => o.text === undefined || o.text === o.label ? o.label : o.label + ' | ' + toBraces(o.text)).join('\n')
}

function setOptions(field, text) {
    field.options = String(text || '').split('\n').map(line => line.trim()).filter(Boolean).map(line => {
        const cut = line.indexOf('|')
        if (cut < 0) return { label: line, text: line }
        return { label: line.slice(0, cut).trim(), text: toSpans(line.slice(cut + 1).trim()) }
    })
}

watch(() => props.modelValue, async open => {
    if (!open) return
    current.value = null
    if (placeholder_keys.value.length === 0) {
        try {
            placeholder_keys.value = await hr.fetchPersonnelPlaceholders()
        } catch (e) {
            toasts.error(e.message || t('HrView.personnel.error'))
        }
    }
})

async function save() {
    current.value.fields.forEach(ensureKey)
    const unnamed = current.value.fields.some(f => !f.key || !f.label)
    if (unnamed) {
        toasts.warning(t('HrView.personnel.templates.fieldUnnamed'))
        return
    }
    saving.value = true
    try {
        const saved = await hr.savePersonnelTemplate(current.value)
        current.value.id = saved.id
        toasts.success(t('HrView.personnel.templates.saved'))
        emit('changed')
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        saving.value = false
    }
}

async function remove() {
    const restore = !!current.value.default_key
    const answer = await alerts.question(
        restore ? t('HrView.personnel.templates.restoreConfirm') : t('HrView.personnel.templates.deleteConfirm', { name: current.value.name }),
        restore ? t('HrView.personnel.templates.restore') : t('HrView.personnel.templates.delete'),
        restore ? t('HrView.personnel.templates.restore') : t('HrView.personnel.templates.delete'),
        t('HrView.cancel')
    )
    if (!answer?.isConfirmed) return
    try {
        await hr.deletePersonnelTemplate(current.value.id)
        current.value = null
        emit('changed')
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    }
}
</script>

<style scoped>
.hr-templates__title {
    display: flex;
    align-items: center;
}

.hr-templates__body {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-lg);
}

.hr-templates__list {
    flex: 0 0 280px;
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
}

.hr-templates__new {
    flex: 0 0 auto;
}

.hr-templates__editor {
    flex: 1 1 480px;
    min-width: 0;
}

.hr-templates__html {
    margin-top: var(--oserp-gap);
}

.hr-templates__placeholders {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
    margin: var(--oserp-gap-sm) 0;
}

.hr-templates__fields-head {
    display: flex;
    align-items: baseline;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
    margin: var(--oserp-gap-lg) 0 var(--oserp-gap-sm);
}

.hr-templates__heading {
    margin: 0;
    font-size: 0.9375rem;
    font-weight: 600;
}

.hr-templates__field-type {
    margin-left: var(--oserp-gap-sm);
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.hr-templates__field-actions {
    display: flex;
    justify-content: flex-end;
    gap: var(--oserp-gap-sm);
}

.hr-templates__options {
    margin-top: var(--oserp-gap);
}

.hr-templates__hint {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.hr-templates__actions {
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
}
</style>
