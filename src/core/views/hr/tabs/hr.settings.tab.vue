<!-- src/core/views/hr/tabs/hr.settings.tab.vue -->
<!--
    Personalakten: links die Mitarbeiterliste, rechts die Akte des gewählten
    Mitarbeiters mit Stammdaten, Gehalt und Dokumenten.

    Die häufigen Handgriffe liegen obenauf:
    - „Mitarbeiter einstellen" führt in einer Maske zu Akte, Vertrag und
      Unterlagen.
    - In der Akte öffnet je Ablagefach ein Knopf (Abmahnung, Kündigung,
      Vertrag, Zeugnis …) sofort die passenden Vorlagen.
    - Die Leiste „Anstehend" zeigt, was demnächst Aufmerksamkeit braucht:
      Probezeit, Befristung, Ein- und Austritt, Geburtstag, Jubiläum.

    Der ganze Reiter verlangt das Recht Personalverwaltung („hr_management",
    Backend prüft dasselbe); der Hub blendet ihn ohne das Recht aus.
-->
<template>
    <div>
        <div class="hr-personnel__bar">
            <template v-if="canManage">
                <v-btn color="primary" prepend-icon="mdi-account-plus-outline" @click="hireDialog = true">
                    {{ t('HrView.personnel.hire.title') }}
                </v-btn>
                <v-btn variant="tonal" prepend-icon="mdi-file-cog-outline" @click="templatesDialog = true">
                    {{ t('HrView.personnel.templates.title') }}
                </v-btn>
                <v-spacer />
                <v-menu>
                    <template #activator="{ props: menu }">
                        <v-btn v-bind="menu" variant="text" prepend-icon="mdi-dots-vertical">{{ t('HrView.personnel.more') }}</v-btn>
                    </template>
                    <v-list density="compact">
                        <v-list-item
                            prepend-icon="mdi-account-check-outline"
                            :title="t('HrView.personnel.staff.title')"
                            :subtitle="t('HrView.personnel.staff.menuHint', nonStaffCount)"
                            @click="staffDialog = true"
                        />
                        <v-list-item prepend-icon="mdi-clipboard-outline" :title="t('HrView.personnel.blankQuestionnaire')" @click="printBlank" />
                        <v-list-item prepend-icon="mdi-table-arrow-down" :title="t('HrView.personnel.export')" :subtitle="t('HrView.personnel.exportHint')" @click="exportCsv" />
                        <v-list-item
                            :prepend-icon="showInactive ? 'mdi-checkbox-marked-outline' : 'mdi-checkbox-blank-outline'"
                            :title="t('HrView.personnel.showInactive')"
                            @click="toggleInactive"
                        />
                    </v-list>
                </v-menu>
            </template>
            <span v-else class="hr-personnel__intro">{{ t('HrView.settings.title') }}</span>
        </div>

        <v-progress-linear v-if="loading" indeterminate color="primary" class="hr-personnel__progress" />

        <!-- Anstehende Termine -->
        <div v-if="upcoming.length" class="hr-personnel__upcoming">
            <span class="hr-personnel__upcoming-label">
                <v-icon size="small" class="me-1">mdi-calendar-clock-outline</v-icon>{{ t('HrView.personnel.upcoming.title') }}
            </span>
            <v-chip
                v-for="(event, index) in upcoming"
                :key="index"
                size="small"
                variant="tonal"
                :color="upcomingColor(event.kind)"
                :prepend-icon="upcomingIcon(event.kind)"
                @click="select(event.employee_id)"
            >
                {{ t('HrView.personnel.upcoming.' + event.kind, { name: event.name, date: formatDate(event.date), years: event.years }) }}
            </v-chip>
        </div>

        <v-row density="comfortable">
            <!-- Mitarbeiterliste -->
            <v-col cols="12" md="4" lg="3">
                <section-card :title="t('HrView.settings.employee')" icon="mdi-account-group-outline" plain>
                    <div class="hr-personnel__search">
                        <v-text-field
                            v-model="search"
                            :placeholder="t('HrView.personnel.search')"
                            prepend-inner-icon="mdi-magnify"
                            clearable
                        />
                    </div>
                    <p v-if="!loading && visibleEmployees.length === 0" class="hr-personnel__empty">
                        {{ t('HrView.settings.noEmployees') }}
                    </p>
                    <v-list density="compact" class="hr-personnel__list">
                        <v-list-item
                            v-for="emp in visibleEmployees"
                            :key="emp.employee_id"
                            :active="emp.employee_id === selected_id"
                            color="primary"
                            @click="select(emp.employee_id)"
                        >
                            <v-list-item-title :class="{ 'hr-personnel__inactive': emp.deleted }">{{ emp.name }}</v-list-item-title>
                            <v-list-item-subtitle>
                                {{ emp.job_title || (emp.deleted ? t('HrView.personnel.inactive') : emp.login) }}
                            </v-list-item-subtitle>
                            <template v-if="canManage" #append>
                                <v-icon
                                    v-if="deadline(emp)"
                                    size="small"
                                    color="warning"
                                    :title="deadline(emp)"
                                >mdi-calendar-alert</v-icon>
                                <v-icon
                                    v-if="emp.missing?.length && !emp.deleted"
                                    size="small"
                                    color="warning"
                                    class="ms-1"
                                    :title="missingText(emp)"
                                >mdi-clipboard-alert-outline</v-icon>
                                <v-chip v-if="emp.warning_count > 0" size="x-small" color="error" variant="tonal" class="ms-1" prepend-icon="mdi-alert-octagon-outline" :title="t('HrView.personnel.warnings', emp.warning_count)">
                                    {{ emp.warning_count }}
                                </v-chip>
                                <v-chip v-if="emp.document_count > 0" size="x-small" variant="tonal" class="ms-1" prepend-icon="mdi-paperclip">
                                    {{ emp.document_count }}
                                </v-chip>
                            </template>
                        </v-list-item>
                    </v-list>
                </section-card>
            </v-col>

            <!-- Personalakte -->
            <v-col cols="12" md="8" lg="9">
                <div v-if="!current" class="hr-personnel__placeholder">
                    <v-icon size="48">mdi-account-box-outline</v-icon>
                    <p>{{ t('HrView.personnel.selectEmployee') }}</p>
                    <v-btn v-if="canManage" color="primary" variant="tonal" prepend-icon="mdi-account-plus-outline" @click="hireDialog = true">
                        {{ t('HrView.personnel.hire.title') }}
                    </v-btn>
                </div>

                <template v-else>
                    <div class="hr-personnel__head">
                        <h2 class="hr-personnel__name">{{ current.name }}</h2>
                        <v-chip v-if="current.personnel_number" size="small" variant="tonal">
                            {{ t('HrView.personnel.personnelNumber', { number: current.personnel_number }) }}
                        </v-chip>
                        <v-chip v-if="current.entry_date" size="small" variant="tonal" prepend-icon="mdi-calendar-start">
                            {{ t('HrView.personnel.since', { date: formatDate(current.entry_date) }) }}
                        </v-chip>
                        <v-chip v-if="current.exit_date" size="small" color="grey" variant="tonal" prepend-icon="mdi-calendar-end">
                            {{ t('HrView.personnel.until', { date: formatDate(current.exit_date) }) }}
                        </v-chip>
                        <v-chip v-if="current.deleted" size="small" color="grey" variant="tonal">{{ t('HrView.personnel.inactive') }}</v-chip>
                        <v-chip v-if="deadline(current)" size="small" color="warning" variant="tonal" prepend-icon="mdi-calendar-alert">
                            {{ deadline(current) }}
                        </v-chip>
                        <v-chip v-if="current.warning_count > 0" size="small" color="error" variant="tonal" prepend-icon="mdi-alert-octagon-outline" @click="section = 'documents'">
                            {{ t('HrView.personnel.warnings', current.warning_count) }}
                        </v-chip>
                        <v-chip
                            v-if="canManage && current.missing?.length"
                            size="small"
                            color="warning"
                            variant="tonal"
                            prepend-icon="mdi-clipboard-alert-outline"
                            :title="missingText(current)"
                            @click="section = 'questionnaire'"
                        >
                            {{ t('HrView.personnel.missingCount', current.missing.length) }}
                        </v-chip>
                    </div>

                    <!-- Schnellknöpfe: je Ablagefach mit Vorlagen einer -->
                    <div v-if="canManage" class="hr-personnel__quick">
                        <v-btn
                            v-for="group in templateGroups"
                            :key="group.key"
                            size="small"
                            variant="tonal"
                            :prepend-icon="group.icon"
                            @click="openLetter(group.key)"
                        >
                            {{ group.name }}
                        </v-btn>
                        <v-btn size="small" variant="tonal" prepend-icon="mdi-card-account-details-outline" :loading="printingSheet" @click="printMasterSheet">
                            {{ t('HrView.personnel.masterSheet') }}
                        </v-btn>
                    </div>

                    <v-tabs v-model="section" color="primary" density="compact" class="hr-personnel__tabs">
                        <v-tab v-if="canManage" value="questionnaire" prepend-icon="mdi-card-account-details-outline">
                            {{ t('HrView.personnel.tabs.questionnaire') }}
                        </v-tab>
                        <v-tab value="salary" prepend-icon="mdi-cash-multiple">
                            {{ t('HrView.personnel.tabs.salary') }}
                        </v-tab>
                        <v-tab v-if="canManage" value="documents" prepend-icon="mdi-folder-account-outline">
                            {{ t('HrView.personnel.tabs.documents') }}
                            <v-chip v-if="file?.documents?.length" size="x-small" variant="tonal" class="ms-1">{{ file.documents.length }}</v-chip>
                        </v-tab>
                    </v-tabs>

                    <v-progress-linear v-if="fileLoading" indeterminate color="primary" />

                    <template v-if="section === 'questionnaire' && file">
                        <HrPersonnelQuestionnaire
                            ref="questionnaire"
                            :employee_id="current.employee_id"
                            :data="file.data"
                            :missing="current.missing || []"
                            @saved="onQuestionnaireSaved"
                        />
                    </template>

                    <template v-if="section === 'salary'">
                        <HrPersonnelSalary v-if="currentSalary" :salary="currentSalary" />
                        <p v-else class="hr-personnel__empty">{{ t('HrView.personnel.salary.inactive') }}</p>
                    </template>

                    <template v-if="section === 'documents' && file">
                        <HrPersonnelDocuments
                            :employee_id="current.employee_id"
                            :documents="file.documents"
                            :categories="categories"
                            @changed="reloadFile"
                            @letter="openLetter(null)"
                        />
                    </template>
                </template>
            </v-col>
        </v-row>

        <HrPersonnelLetterDialog
            v-model="letterDialog"
            :employee="current"
            :templates="templates"
            :categories="categories"
            :category_key="letterCategory"
            @saved="onLetterSaved"
            @data-changed="reloadFile"
        />
        <HrPersonnelHireDialog
            v-model="hireDialog"
            :employees="employees"
            :templates="templates"
            :categories="categories"
            :suggest="overview.suggest || {}"
            @hired="onHired"
        />
        <HrPersonnelStaffDialog
            v-model="staffDialog"
            :accounts="overview.accounts || []"
            @changed="onStaffChanged"
        />
        <HrPersonnelTemplatesDialog
            v-model="templatesDialog"
            :templates="templates"
            :categories="categories"
            @changed="loadOverview"
        />
    </div>
</template>

<script setup>
import { ref, computed, onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import { hrStore } from '@/core/stores/hr.store.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import SectionCard from '@/core/components/layout/section-card.vue'
import HrPersonnelQuestionnaire from './personnel/hr.personnel.questionnaire.vue'
import HrPersonnelSalary from './personnel/hr.personnel.salary.vue'
import HrPersonnelDocuments from './personnel/hr.personnel.documents.vue'
import HrPersonnelLetterDialog from './personnel/hr.personnel.letter.dialog.vue'
import HrPersonnelHireDialog from './personnel/hr.personnel.hire.dialog.vue'
import HrPersonnelTemplatesDialog from './personnel/hr.personnel.templates.dialog.vue'
import HrPersonnelStaffDialog from './personnel/hr.personnel.staff.dialog.vue'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'
import { openBase64Pdf, downloadBase64File } from '@/core/utils/download.js'

// Vorwarnzeit für Fristen in der Mitarbeiterliste (Tage)
const DEADLINE_WARNING_DAYS = 45

// Darstellung der anstehenden Termine (Art → Symbol, Farbe)
const UPCOMING_STYLE = {
    probation_end: { icon: 'mdi-timer-sand', color: 'warning' },
    limited_until: { icon: 'mdi-calendar-alert', color: 'warning' },
    exit_date: { icon: 'mdi-calendar-end', color: 'grey' },
    entry_date: { icon: 'mdi-calendar-start', color: 'success' },
    birthday: { icon: 'mdi-cake-variant-outline', color: 'info' },
    anniversary: { icon: 'mdi-medal-outline', color: 'info' },
}

const { t, te, locale } = useI18n()
const hr = hrStore()
const oserp = oserpStore()

const canManage = computed(() => oserp.canManageHr())

const loading = ref(false)
const fileLoading = ref(false)
const printingSheet = ref(false)
const showInactive = ref(false)
const search = ref('')

const hr_salary_settings = ref([])   // Zeilen aus getSalarySettings
const overview = ref({ employees: [], upcoming: [], categories: [], templates: [], suggest: {} })
const selected_id = ref(null)
const file = ref(null)               // Personalakte des gewählten Mitarbeiters
const section = ref('salary')
const questionnaire = ref(null)
const letterDialog = ref(false)
const letterCategory = ref(null)
const hireDialog = ref(false)
const templatesDialog = ref(false)
const staffDialog = ref(false)

const categories = computed(() => overview.value.categories || [])
const templates = computed(() => overview.value.templates || [])
const nonStaffCount = computed(() => (overview.value.accounts || []).filter(a => !a.is_staff).length)
const upcoming = computed(() => canManage.value ? overview.value.upcoming || [] : [])

// Mit Recht: Personalübersicht (auch Ausgeschiedene). Ohne: die Gehaltsliste wie bisher.
const employees = computed(() => canManage.value
    ? overview.value.employees || []
    : hr_salary_settings.value.map(s => ({ employee_id: s.employee_id, name: s.name, login: s.login, deleted: false })))

const visibleEmployees = computed(() => {
    const term = (search.value || '').trim().toLowerCase()
    if (!term) return employees.value
    return employees.value.filter(e => [e.name, e.login, e.job_title, e.personnel_number]
        .some(v => String(v || '').toLowerCase().includes(term)))
})

const current = computed(() => employees.value.find(e => e.employee_id === selected_id.value) || null)
const currentSalary = computed(() => hr_salary_settings.value.find(s => s.employee_id === selected_id.value) || null)

function categoryName(key) {
    const i18nKey = 'HrView.personnel.categories.' + key
    if (te(i18nKey)) return t(i18nKey)
    return categories.value.find(c => c.key === key)?.name || key
}

// Ablagefächer, für die es Vorlagen gibt — je eines ein Schnellknopf
const templateGroups = computed(() => {
    const list = []
    for (const tpl of templates.value) {
        if (list.some(g => g.key === tpl.category)) continue
        const category = categories.value.find(c => c.key === tpl.category)
        list.push({ key: tpl.category, name: categoryName(tpl.category), icon: category?.icon || 'mdi-file-document-outline' })
    }
    return list
})

function formatDate(value) {
    if (!value) return ''
    const date = new Date(value + 'T00:00:00')
    return isNaN(date) ? '' : date.toLocaleDateString(locale.value, { day: '2-digit', month: '2-digit', year: 'numeric' })
}

function upcomingIcon(kind) { return UPCOMING_STYLE[kind]?.icon || 'mdi-calendar' }
function upcomingColor(kind) { return UPCOMING_STYLE[kind]?.color || 'default' }

// Nächste Frist eines Mitarbeiters innerhalb der Vorwarnzeit: Probezeit oder Befristung
function deadline(emp) {
    const today = new Date()
    today.setHours(0, 0, 0, 0)
    const limit = new Date(today.getTime() + DEADLINE_WARNING_DAYS * 86400000)
    for (const [field, key] of [['probation_end', 'probationEnds'], ['limited_until', 'limitedEnds']]) {
        if (!emp?.[field]) continue
        const date = new Date(emp[field] + 'T00:00:00')
        if (date >= today && date <= limit) return t('HrView.personnel.' + key, { date: formatDate(emp[field]) })
    }
    return ''
}

// Welche Angaben für Lohnabrechnung und Schreiben noch fehlen
function missingText(emp) {
    if (!emp?.missing?.length) return ''
    return t('HrView.personnel.missing', { fields: emp.missing.map(key => t('HrView.personnel.questionnaire.fields.' + key)).join(', ') })
}

async function loadOverview() {
    if (!canManage.value) return
    try {
        overview.value = await hr.fetchPersonnelOverview(showInactive.value)
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    }
}

async function load() {
    loading.value = true
    try {
        const [salary] = await Promise.all([hr.fetchSalarySettings(), loadOverview()])
        hr_salary_settings.value = salary
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        loading.value = false
    }
}

async function reloadFile() {
    if (!canManage.value || !selected_id.value) return
    fileLoading.value = true
    try {
        const [result] = await Promise.all([hr.fetchPersonnelFile(selected_id.value), loadOverview()])
        file.value = result
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        fileLoading.value = false
    }
}

async function select(employee_id) {
    if (employee_id === selected_id.value) return
    // Ungespeicherte Angaben in den Stammdaten nicht stillschweigend verwerfen
    if (questionnaire.value?.dirty) {
        const answer = await alerts.question(
            t('HrView.personnel.discardConfirm'),
            t('HrView.personnel.questionnaire.unsaved'),
            t('HrView.personnel.discard'),
            t('HrView.cancel')
        )
        if (!answer?.isConfirmed) return
    }
    selected_id.value = employee_id
    file.value = null
    if (!canManage.value) {
        section.value = 'salary'
        return
    }
    if (section.value === 'salary' && !currentSalary.value) section.value = 'questionnaire'
    fileLoading.value = true
    try {
        file.value = await hr.fetchPersonnelFile(employee_id)
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        fileLoading.value = false
    }
}

function onQuestionnaireSaved(data) {
    if (file.value) file.value.data = data
    loadOverview()
}

function openLetter(category_key) {
    letterCategory.value = category_key
    letterDialog.value = true
}

// Ein Schreiben wurde abgelegt: Akte zeigen — dort liegt es jetzt obenauf
async function onLetterSaved() {
    section.value = 'documents'
    await reloadFile()
}

// Neuer Mitarbeiter: Listen neu laden und seine Akte öffnen
async function onHired(employee_id) {
    await load()
    if (selected_id.value !== employee_id) {
        section.value = 'documents'
        await select(employee_id)
    } else {
        await reloadFile()
    }
}

// Auswahl „Wer ist Mitarbeiter?" geändert: Liste neu laden; ist die offene
// Akte jetzt ausgenommen, den ersten verbliebenen Mitarbeiter zeigen
async function onStaffChanged() {
    await loadOverview()
    hr_salary_settings.value = await hr.fetchSalarySettings().catch(() => hr_salary_settings.value)
    if (selected_id.value && !employees.value.some(e => e.employee_id === selected_id.value)) {
        selected_id.value = null
        file.value = null
        if (employees.value.length) await select(employees.value[0].employee_id)
    }
}

async function toggleInactive() {
    showInactive.value = !showInactive.value
    await loadOverview()
}

async function printBlank() {
    try {
        const result = await hr.fetchPersonnelQuestionnairePdf(0, true)
        openBase64Pdf(result.pdf, result.filename)
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    }
}

// Gedruckt wird der gespeicherte Stand — offene Änderungen vorher sichern
async function printMasterSheet() {
    if (questionnaire.value?.dirty && !(await questionnaire.value.save())) return
    printingSheet.value = true
    try {
        const result = await hr.fetchPersonnelMasterSheetPdf(current.value.employee_id)
        openBase64Pdf(result.pdf, result.filename)
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    } finally {
        printingSheet.value = false
    }
}

// Stammdaten aller Mitarbeiter als CSV (Semikolon, mit BOM — so öffnet Excel
// die Datei ohne Import-Assistent und zeigt Umlaute richtig)
async function exportCsv() {
    try {
        const rows = await hr.fetchPersonnelExport(showInactive.value)
        if (!rows.length) {
            toasts.info(t('HrView.personnel.exportEmpty'))
            return
        }
        const columns = Object.keys(rows[0])
        const head = columns.map(key => {
            const i18nKey = 'HrView.personnel.questionnaire.fields.' + key
            return te(i18nKey) ? t(i18nKey) : (te('HrView.settings.' + key) ? t('HrView.settings.' + key) : key)
        })
        const cell = (key, value) => {
            if (value === null || value === undefined) return ''
            if (typeof value === 'boolean') return value ? t('HrView.personnel.yes') : t('HrView.personnel.no')
            const optionKey = 'HrView.personnel.questionnaire.options.' + key + '.' + value
            let text = te(optionKey) ? t(optionKey) : String(value)
            if (/^\d{4}-\d{2}-\d{2}$/.test(text)) text = formatDate(text)
            else if (typeof value === 'number') text = String(value).replace('.', ',')
            return '"' + text.replace(/"/g, '""') + '"'
        }
        const lines = [head.map(h => '"' + h.replace(/"/g, '""') + '"').join(';')]
            .concat(rows.map(row => columns.map(key => cell(key, row[key])).join(';')))
        const bytes = new TextEncoder().encode('﻿' + lines.join('\r\n'))
        let binary = ''
        bytes.forEach(b => { binary += String.fromCharCode(b) })
        downloadBase64File(btoa(binary), t('HrView.personnel.exportFile') + '.csv', 'text/csv;charset=utf-8')
    } catch (e) {
        toasts.error(e.message || t('HrView.personnel.error'))
    }
}

onMounted(() => {
    if (canManage.value) section.value = 'questionnaire'
    load()
})
</script>

<style scoped>
.hr-personnel__bar {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
    margin-bottom: var(--oserp-gap);
}

.hr-personnel__intro,
.hr-personnel__empty {
    font-size: 0.875rem;
    color: var(--oserp-text-muted);
}

.hr-personnel__empty {
    padding: var(--oserp-gap);
}

.hr-personnel__progress {
    margin-bottom: var(--oserp-gap);
}

.hr-personnel__upcoming {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
    margin-bottom: var(--oserp-gap);
}

.hr-personnel__upcoming-label {
    display: inline-flex;
    align-items: center;
    margin-right: var(--oserp-gap-xs);
    font-size: 0.8125rem;
    font-weight: 600;
    color: var(--oserp-text-muted);
}

.hr-personnel__search {
    padding: var(--oserp-gap-sm);
}

.hr-personnel__list {
    max-height: 70vh;
    overflow-y: auto;
}

.hr-personnel__inactive {
    color: var(--oserp-text-muted);
    text-decoration: line-through;
}

.hr-personnel__placeholder {
    padding: var(--oserp-gap-xl);
    text-align: center;
    color: var(--oserp-text-muted);
    border: 1px dashed var(--oserp-border);
    border-radius: var(--oserp-radius);
}

.hr-personnel__head {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
    margin-bottom: var(--oserp-gap-sm);
}

.hr-personnel__name {
    margin: 0;
    font-size: 1.25rem;
    font-weight: var(--oserp-section-title-weight);
}

.hr-personnel__quick {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
    margin-bottom: var(--oserp-gap-sm);
}

.hr-personnel__tabs {
    margin-bottom: var(--oserp-gap);
}
</style>
