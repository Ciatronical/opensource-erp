<!-- src/core/views/hr/tabs/personnel/hr.personnel.hire.dialog.vue -->
<!--
    Mitarbeiter einstellen — in einer Minute:

    1. Eine Maske mit den Angaben, die Vertrag und Lohnbüro brauchen. Was im
       Betrieb üblich ist (Wochenstunden, Urlaubstage, nächste
       Personalnummer), ist vorbelegt; die Beschäftigungsart stellt die
       übrigen Vorgaben passend ein.
    2. Unterlagen: Arbeitsvertrag und weitere Schreiben sind aus diesen
       Angaben bereits fertig. Ein Klick legt alles in der Personalakte ab und
       öffnet ein einziges PDF zum Drucken.

    Alles Weitere (Steuer-ID, Krankenkasse, Bankverbindung) trägt der
    Mitarbeiter in den mitgedruckten Personalfragebogen ein.
-->
<template>
    <v-dialog :model-value="modelValue" max-width="920" scrollable persistent @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="hr-hire__title">
                <v-icon class="me-2">mdi-account-plus-outline</v-icon>
                {{ step === 'data' ? t('HrView.personnel.hire.title') : t('HrView.personnel.hire.documentsTitle', { name: hired?.name || '' }) }}
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" @click="close" />
            </v-card-title>
            <v-divider />

            <!-- Schritt 1: Angaben -->
            <v-card-text v-if="step === 'data'">
                <v-form ref="formRef" @submit.prevent="hire">
                    <v-defaults-provider :defaults="fieldDefaults">
                        <h4 class="hr-hire__group">{{ t('HrView.personnel.hire.person') }}</h4>
                        <v-row density="compact">
                            <v-col cols="12" sm="3">
                                <v-btn-toggle v-model="form.salutation" density="compact" color="primary" variant="outlined" divided mandatory class="hr-hire__toggle">
                                    <v-btn v-for="value in SALUTATIONS" :key="value" :value="value">
                                        {{ t('HrView.personnel.questionnaire.options.salutation.' + value) }}
                                    </v-btn>
                                </v-btn-toggle>
                            </v-col>
                            <v-col cols="12" sm="3">
                                <v-text-field v-model="form.first_name" :label="label('first_name') + ' *'" :rules="[required]" autofocus />
                            </v-col>
                            <v-col cols="12" sm="3">
                                <v-text-field v-model="form.last_name" :label="label('last_name') + ' *'" :rules="[required]" />
                            </v-col>
                            <v-col cols="12" sm="3">
                                <v-text-field v-model="form.birth_date" type="date" :label="label('birth_date')" />
                            </v-col>
                            <v-col cols="12" sm="6">
                                <v-text-field v-model="form.street" :label="label('street')" />
                            </v-col>
                            <v-col cols="4" sm="2">
                                <v-text-field v-model="form.zipcode" :label="label('zipcode')" @blur="fillCity" />
                            </v-col>
                            <v-col cols="8" sm="4">
                                <v-text-field v-model="form.city" :label="label('city')" />
                            </v-col>
                        </v-row>

                        <h4 class="hr-hire__group">{{ t('HrView.personnel.hire.job') }}</h4>
                        <v-row density="compact">
                            <v-col cols="12" sm="6">
                                <v-combobox v-model="form.job_title" :label="label('job_title')" :items="suggest.job_titles || []" variant="outlined" density="compact" hide-details="auto" />
                            </v-col>
                            <v-col cols="12" sm="6">
                                <v-select v-model="form.employment_type" :label="label('employment_type')" :items="employmentItems" @update:model-value="applyEmploymentType" />
                            </v-col>
                            <v-col cols="6" sm="3">
                                <v-text-field v-model="form.entry_date" type="date" :label="label('entry_date') + ' *'" :rules="[required]" />
                            </v-col>
                            <v-col cols="6" sm="3">
                                <v-select v-model="form.probation_months" :label="t('HrView.personnel.hire.probation')" :items="probationItems" />
                            </v-col>
                            <v-col cols="6" sm="3">
                                <v-text-field
                                    v-model="form.limited_until"
                                    type="date"
                                    :label="label('limited_until')"
                                    :hint="t('HrView.personnel.hire.limitedHint')"
                                    clearable
                                />
                            </v-col>
                            <v-col cols="6" sm="3">
                                <v-text-field v-model="form.personnel_number" :label="label('personnel_number')" />
                            </v-col>
                            <v-col cols="4" sm="3">
                                <v-text-field v-model="form.weekly_hours" type="number" min="0" step="0.25" :label="label('weekly_hours')" @update:model-value="touched.add('weekly_hours')" />
                            </v-col>
                            <v-col cols="4" sm="3">
                                <v-text-field v-model="form.work_days" type="number" min="1" max="7" step="0.5" :label="label('work_days')" @update:model-value="touched.add('work_days')" />
                            </v-col>
                            <v-col cols="4" sm="3">
                                <v-text-field
                                    v-model="form.vacation_days"
                                    type="number"
                                    min="0"
                                    step="0.5"
                                    :label="label('vacation_days')"
                                    :hint="t('HrView.personnel.hire.vacationHint', { days: minimumVacation })"
                                    @update:model-value="touched.add('vacation_days')"
                                />
                            </v-col>
                        </v-row>

                        <h4 class="hr-hire__group">{{ t('HrView.personnel.hire.pay') }}</h4>
                        <v-row density="compact">
                            <v-col cols="12" sm="5">
                                <v-btn-toggle v-model="form.wage_type" density="compact" color="primary" variant="outlined" divided mandatory class="hr-hire__toggle" @update:model-value="touched.add('wage_type')">
                                    <v-btn v-for="value in WAGE_TYPES" :key="value" :value="value">
                                        {{ t('HrView.personnel.questionnaire.options.wage_type.' + value) }}
                                    </v-btn>
                                </v-btn-toggle>
                            </v-col>
                            <v-col cols="12" sm="4">
                                <v-text-field
                                    v-model="form.wage"
                                    type="number"
                                    min="0"
                                    step="0.01"
                                    suffix="€"
                                    :label="form.wage_type === 'hourly' ? label('hourly_wage') : t('HrView.settings.brutto')"
                                    :hint="monthlyEstimate"
                                    :persistent-hint="!!monthlyEstimate"
                                />
                            </v-col>
                        </v-row>
                    </v-defaults-provider>
                </v-form>
            </v-card-text>

            <!-- Schritt 2: Unterlagen -->
            <v-card-text v-else>
                <v-alert type="success" variant="tonal" density="compact" class="hr-hire__done">
                    {{ t('HrView.personnel.hire.created', { name: hired.name, number: hired.personnel_number }) }}
                    <div class="hr-hire__login">{{ t('HrView.personnel.hire.loginHint', { login: hired.login }) }}</div>
                </v-alert>

                <p class="hr-hire__intro">{{ t('HrView.personnel.hire.documentsIntro') }}</p>
                <v-progress-linear v-if="preparing" indeterminate color="primary" />

                <v-list density="compact" class="hr-hire__list">
                    <v-list-item v-for="item in items" :key="item.key" class="hr-hire__item">
                        <template #prepend>
                            <v-icon v-if="item.document_id" color="success">mdi-check-circle</v-icon>
                            <v-checkbox-btn v-else v-model="item.selected" :disabled="item.open > 0 || creating" color="primary" />
                        </template>
                        <v-list-item-title>{{ item.name }}</v-list-item-title>
                        <v-list-item-subtitle>{{ item.description }}</v-list-item-subtitle>
                        <template #append>
                            <v-chip v-if="item.document_id" size="x-small" color="success" variant="tonal">{{ t('HrView.personnel.hire.filed') }}</v-chip>
                            <template v-else-if="item.template">
                                <v-chip v-if="item.open > 0" size="x-small" color="warning" variant="tonal" class="me-1">
                                    {{ t('HrView.personnel.letter.openBrackets', item.open) }}
                                </v-chip>
                                <v-btn size="small" variant="text" prepend-icon="mdi-pencil-outline" :disabled="creating" @click="edit(item)">
                                    {{ item.open > 0 ? t('HrView.personnel.hire.fill') : t('HrView.personnel.hire.adjust') }}
                                </v-btn>
                            </template>
                        </template>
                    </v-list-item>
                </v-list>
            </v-card-text>

            <v-divider />
            <v-card-actions class="hr-hire__actions">
                <template v-if="step === 'data'">
                    <span class="hr-hire__note">{{ t('HrView.personnel.hire.note') }}</span>
                    <v-spacer />
                    <v-btn variant="text" @click="close">{{ t('HrView.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="hiring" prepend-icon="mdi-account-check-outline" @click="hire">
                        {{ t('HrView.personnel.hire.submit') }}
                    </v-btn>
                </template>
                <template v-else>
                    <v-spacer />
                    <v-btn variant="text" :disabled="creating" @click="finish">{{ t('HrView.personnel.hire.later') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="creating" :disabled="preparing || !anythingToPrint" prepend-icon="mdi-printer-check" @click="createAndPrint">
                        {{ t('HrView.personnel.hire.createAndPrint') }}
                    </v-btn>
                </template>
            </v-card-actions>
        </v-card>

        <HrPersonnelLetterDialog
            v-model="letterDialog"
            :employee="hired"
            :templates="templates"
            :categories="categories"
            :preset="editing?.template || null"
            quiet
            @saved="onLetterSaved"
        />
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { hrStore } from '@/core/stores/hr.store.js'
import HrPersonnelLetterDialog from './hr.personnel.letter.dialog.vue'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'
import { openBase64Pdf } from '@/core/utils/download.js'
import { initialValues, fillLetter, openBrackets, appliedData } from './letter.fill.js'
import { SALUTATIONS, EMPLOYMENT_TYPES, WAGE_TYPES } from './personnel.options.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    employees: { type: Array, default: () => [] },
    templates: { type: Array, default: () => [] },
    categories: { type: Array, default: () => [] },
    // Vorschlagswerte aus getPersonnelOverview: nächste Personalnummer, übliche Werte
    suggest: { type: Object, default: () => ({}) },
})
// hired: Mitarbeiter wurde angelegt (employee_id); die Übersicht lädt neu
const emit = defineEmits(['update:modelValue', 'hired'])

const { t } = useI18n()
const hr = hrStore()

const fieldDefaults = {
    VTextField: { variant: 'outlined', density: 'compact', hideDetails: 'auto' },
    VSelect: { variant: 'outlined', density: 'compact', hideDetails: 'auto' },
}

// Auswahl der Probezeit in Monaten (gesetzlich höchstens sechs)
const PROBATION_MONTHS = [0, 1, 3, 6]
// Gesetzlicher Mindesturlaub: vier Wochen (§ 3 BUrlG)
const MINIMUM_VACATION_WEEKS = 4
// Wochen je Monat für die Hochrechnung eines Stundenlohns
const WEEKS_PER_MONTH = 4.33
// Übliche Vorgaben je Beschäftigungsart; nur für Felder, die der Benutzer noch nicht angefasst hat
const TYPE_PRESETS = {
    part_time: { weekly_hours: 20 },
    minijob: { weekly_hours: 10, work_days: 2, wage_type: 'hourly' },
    working_student: { weekly_hours: 20, wage_type: 'hourly' },
    temporary: { wage_type: 'hourly' },
}

const step = ref('data')
const formRef = ref(null)
const form = ref({})
const touched = ref(new Set())
const hiring = ref(false)
const hired = ref(null)
const items = ref([])
const preparing = ref(false)
const creating = ref(false)
const letterDialog = ref(false)
const editing = ref(null)

const required = v => !!String(v ?? '').trim() || t('HrView.personnel.hire.required')

function label(key) {
    return t('HrView.personnel.questionnaire.fields.' + key)
}

const employmentItems = computed(() => EMPLOYMENT_TYPES.map(value => ({ value, title: t('HrView.personnel.questionnaire.options.employment_type.' + value) })))
const probationItems = computed(() => PROBATION_MONTHS.map(value => ({
    value, title: value ? t('HrView.personnel.hire.probationMonths', value) : t('HrView.personnel.hire.probationNone'),
})))

const minimumVacation = computed(() => (Number(form.value.work_days) || 5) * MINIMUM_VACATION_WEEKS)

// Stundenlohn: ungefähres Monatsbrutto als Orientierung (Minijob-Grenze)
const monthlyEstimate = computed(() => {
    if (form.value.wage_type !== 'hourly') return ''
    const amount = Number(form.value.wage) * Number(form.value.weekly_hours) * WEEKS_PER_MONTH
    if (!amount) return ''
    return t('HrView.personnel.hire.monthlyEstimate', { amount: amount.toLocaleString('de-DE', { maximumFractionDigits: 0 }) })
})

const anythingToPrint = computed(() => items.value.some(item => item.selected || item.document_id))

function isoDate(date) {
    return date.getFullYear() + '-' + String(date.getMonth() + 1).padStart(2, '0') + '-' + String(date.getDate()).padStart(2, '0')
}

function reset() {
    const today = new Date()
    step.value = 'data'
    hired.value = null
    items.value = []
    touched.value = new Set()
    form.value = {
        salutation: 'mr', first_name: '', last_name: '', birth_date: '', street: '', zipcode: '', city: '',
        job_title: '', employment_type: 'full_time',
        // Üblicher Beginn: der Erste des nächsten Monats
        entry_date: isoDate(new Date(today.getFullYear(), today.getMonth() + 1, 1)),
        probation_months: 6, limited_until: '',
        personnel_number: props.suggest.personnel_number ? String(props.suggest.personnel_number) : '',
        weekly_hours: props.suggest.weekly_hours ?? 40, work_days: props.suggest.work_days ?? 5,
        vacation_days: props.suggest.vacation_days ?? 30,
        wage_type: 'monthly', wage: '',
    }
}

watch(() => props.modelValue, open => { if (open) reset() })

function applyEmploymentType(type) {
    const preset = {
        weekly_hours: props.suggest.weekly_hours ?? 40, work_days: props.suggest.work_days ?? 5, wage_type: 'monthly',
        ...(TYPE_PRESETS[type] || {}),
    }
    for (const [key, value] of Object.entries(preset)) {
        if (!touched.value.has(key)) form.value[key] = value
    }
    // Weniger Arbeitstage: Urlaub im selben Verhältnis
    if (!touched.value.has('vacation_days')) {
        const full = Number(props.suggest.vacation_days ?? 30)
        const usual = Number(props.suggest.work_days ?? 5)
        form.value.vacation_days = Math.round(full * Number(form.value.work_days) / usual * 2) / 2
    }
}

async function fillCity() {
    const zipcode = (form.value.zipcode || '').trim()
    if (zipcode.length < 4 || form.value.city) return
    const cities = await hr.lookupZipcode(zipcode).catch(() => [])
    if (cities.length === 1 && !form.value.city) form.value.city = cities[0]
}

// Ende der Probezeit: Eintritt plus Monate, minus ein Tag
function probationEnd() {
    const months = Number(form.value.probation_months)
    if (!months || !form.value.entry_date) return ''
    const date = new Date(form.value.entry_date + 'T00:00:00')
    date.setMonth(date.getMonth() + months)
    date.setDate(date.getDate() - 1)
    return isoDate(date)
}

async function hire() {
    const { valid } = await formRef.value.validate()
    if (!valid) return
    const name = (form.value.first_name.trim() + ' ' + form.value.last_name.trim()).toLowerCase()
    if (props.employees.some(e => String(e.name || '').toLowerCase() === name)) {
        const answer = await alerts.question(
            t('HrView.personnel.hire.duplicateConfirm', { name: form.value.first_name.trim() + ' ' + form.value.last_name.trim() }),
            t('HrView.personnel.hire.title'), t('HrView.personnel.hire.submit'), t('HrView.cancel')
        )
        if (!answer?.isConfirmed) return
    }
    hiring.value = true
    try {
        const hourly = form.value.wage_type === 'hourly'
        const data = {
            salutation: form.value.salutation, first_name: form.value.first_name.trim(), last_name: form.value.last_name.trim(),
            birth_date: form.value.birth_date, street: form.value.street, zipcode: form.value.zipcode, city: form.value.city,
            job_title: form.value.job_title || '', employment_type: form.value.employment_type,
            entry_date: form.value.entry_date, probation_end: probationEnd(), limited_until: form.value.limited_until || '',
            personnel_number: form.value.personnel_number,
            weekly_hours: form.value.weekly_hours, work_days: form.value.work_days, vacation_days: form.value.vacation_days,
            wage_type: form.value.wage_type, hourly_wage: hourly ? form.value.wage : '',
        }
        // Lohnabrechnung rechnet mit einem Monatsbrutto: beim Stundenlohn die Hochrechnung
        const brutto = hourly
            ? Math.round(Number(form.value.wage) * Number(form.value.weekly_hours) * WEEKS_PER_MONTH * 100) / 100
            : form.value.wage
        const result = await hr.hirePersonnelEmployee(data, brutto || '', '')
        hired.value = {
            employee_id: result.employee_id, login: result.login,
            name: data.first_name + ' ' + data.last_name, personnel_number: result.data.personnel_number,
        }
        emit('hired', result.employee_id)
        step.value = 'documents'
        await prepareDocuments()
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        hiring.value = false
    }
}

// Unterlagen vorbereiten: Entwurf jeder Einstellungs-Vorlage holen und prüfen, ob noch etwas offen ist
async function prepareDocuments() {
    preparing.value = true
    const token = form.value.limited_until ? 'limited' : form.value.employment_type
    const list = props.templates.filter(tpl => tpl.hiring).map(tpl => ({
        key: tpl.id ? 'id:' + tpl.id : 'key:' + tpl.default_key,
        name: tpl.name, description: tpl.description, template: tpl,
        selected: !tpl.employment_types || tpl.employment_types.split(',').map(s => s.trim()).includes(token),
        open: 0, draft: null, document_id: null,
    }))
    await Promise.all(list.map(async item => {
        try {
            item.draft = await hr.fetchPersonnelLetterDraft(hired.value.employee_id, item.template)
            item.body = fillLetter(item.draft.body, item.draft.fields, initialValues(item.draft.fields), false)
            item.open = openBrackets(item.body)
        } catch {
            item.open = 1
        }
        if (item.open > 0) item.selected = false
    }))
    list.push(
        { key: 'master', name: t('HrView.personnel.masterSheet'), description: t('HrView.personnel.hire.masterSheetText'), selected: true, open: 0, document_id: null },
        { key: 'questionnaire', name: t('HrView.personnel.tabs.questionnaireForm'), description: t('HrView.personnel.hire.questionnaireText'), selected: true, open: 0, document_id: null }
    )
    items.value = list
    preparing.value = false
}

function edit(item) {
    editing.value = item
    letterDialog.value = true
}

function onLetterSaved(document) {
    if (!editing.value || !document) return
    editing.value.document_id = document.id
    editing.value.selected = true
    editing.value.open = 0
}

async function createAndPrint() {
    creating.value = true
    try {
        const ids = []
        let questionnaire = false
        for (const item of items.value) {
            if (item.document_id) { ids.push(item.document_id); continue }
            if (!item.selected) continue
            if (item.key === 'questionnaire') { questionnaire = true; continue }
            if (item.key === 'master') {
                const result = await hr.fetchPersonnelMasterSheetPdf(hired.value.employee_id, true)
                item.document_id = result.document?.id || null
            } else {
                const draft = item.draft
                const result = await hr.savePersonnelLetter(
                    hired.value.employee_id, draft.category, draft.title,
                    { subject: draft.subject, body: item.body, date: draft.date, signature_mode: draft.signature_mode, receipt: draft.receipt },
                    appliedData(draft.fields, initialValues(draft.fields))
                )
                item.document_id = result.document.id
            }
            if (item.document_id) ids.push(item.document_id)
        }
        const merged = await hr.fetchPersonnelDocumentsPdf(ids, questionnaire ? hired.value.employee_id : 0)
        openBase64Pdf(merged.pdf, merged.filename)
        toasts.success(t('HrView.personnel.hire.printed', merged.count))
        finish()
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        creating.value = false
    }
}

function finish() {
    if (hired.value) emit('hired', hired.value.employee_id)
    emit('update:modelValue', false)
}

async function close() {
    if (step.value === 'documents') return finish()
    const dirty = !!(form.value.first_name || form.value.last_name || form.value.street)
    if (dirty) {
        const answer = await alerts.question(
            t('HrView.personnel.hire.discardConfirm'), t('HrView.personnel.hire.title'),
            t('HrView.personnel.discard'), t('HrView.cancel')
        )
        if (!answer?.isConfirmed) return
    }
    emit('update:modelValue', false)
}
</script>

<style scoped>
.hr-hire__title {
    display: flex;
    align-items: center;
}

.hr-hire__group {
    margin: var(--oserp-gap) 0 var(--oserp-gap-sm);
    font-size: 0.875rem;
    font-weight: 600;
    color: var(--oserp-text-muted);
}

.hr-hire__group:first-child {
    margin-top: 0;
}

.hr-hire__toggle {
    width: 100%;
}

.hr-hire__toggle .v-btn {
    flex: 1 1 0;
}

.hr-hire__done {
    margin-bottom: var(--oserp-gap);
}

.hr-hire__login,
.hr-hire__intro,
.hr-hire__note {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.hr-hire__login {
    margin-top: var(--oserp-gap-xs);
}

.hr-hire__intro {
    margin: 0 0 var(--oserp-gap-sm);
}

.hr-hire__item {
    border-bottom: 1px solid var(--oserp-border-soft);
}

.hr-hire__actions {
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}
</style>
