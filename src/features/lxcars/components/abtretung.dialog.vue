<!-- src/features/lxcars/components/abtretung.dialog.vue -->
<!--
    Abtretungserklärung (Unfallschaden): fragt die Unfalldaten ab und erzeugt
    das fertig ausgefüllte Formular — als PDF oder direkt auf dem im Auftrag
    gewählten Drucker. Kunde, Fahrzeug und Werkstatt trägt der Server ein.

    Gespeichert wird je Fahrzeug, ein Eintrag je Unfall. Hat das Fahrzeug
    schon Abtretungserklärungen, stehen sie oben als Liste (neueste zuerst):
    ein Klick lädt den Eintrag ins Formular (ändern, erneut drucken), „Neue
    Abtretungserklärung“ leert es für einen weiteren Unfall, der Papierkorb
    löscht nach Rückfrage. Vorgewählt ist der Eintrag, der in
    diesem Auftrag angelegt wurde, sonst das neue Formular — dort ist
    vorbelegt, was ein importiertes Gutachten schon hergibt.

    „Speichern“ legt die Angaben nur ab, PDF und Drucken speichern sie und
    erzeugen das Formular. Leere Felder bleiben im Formular zum Ausfüllen von
    Hand frei, der Dialog verlangt nichts. Eingabetaste im Formular löst die
    Hauptaktion aus (Drucken, ohne gewählten Drucker PDF).

    Wer zwischen den Einträgen wechselt, verliert nichts: ungespeicherte
    Eingaben bleiben je Eintrag stehen, solange der Dialog offen ist. Stammt
    ein Eintrag von einem anderen Kunden (Halterwechsel), weist der Dialog
    darauf hin — das Formular wird immer auf den Kunden des Auftrags
    ausgestellt.
-->
<template>
    <v-dialog :model-value="modelValue" max-width="760" :persistent="working" @update:model-value="emit('update:modelValue', $event)">
        <section-card :title="t('AbtretungDialog.title')" icon="mdi-file-sign" :subtitle="subtitle">
            <div v-if="loading" class="d-flex justify-center pa-6">
                <v-progress-circular indeterminate color="primary" />
            </div>

            <v-alert v-else-if="loadError" type="error" variant="tonal" density="compact">
                {{ loadError }}
            </v-alert>

            <template v-else>
                <!-- Bisherige Abtretungserklärungen des Fahrzeugs -->
                <template v-if="car_abtretungen_lxcars.length">
                    <div class="text-body-2 font-weight-medium mb-1">
                        {{ kennzeichen ? t('AbtretungDialog.list.titlePlate', { plate: kennzeichen }) : t('AbtretungDialog.list.title') }}
                    </div>
                    <v-list class="abtretung-list" density="compact" lines="two">
                        <v-list-item
                            :active="selected_id === null"
                            color="primary"
                            prepend-icon="mdi-plus-circle-outline"
                            :title="t('AbtretungDialog.list.new')"
                            :subtitle="t('AbtretungDialog.list.newHint')"
                            @click="select(null)"
                        />
                        <v-list-item
                            v-for="a in car_abtretungen_lxcars"
                            :key="a.id"
                            :active="selected_id === a.id"
                            color="primary"
                            prepend-icon="mdi-file-sign"
                            :title="entryTitle(a)"
                            :subtitle="entrySubtitle(a)"
                            @click="select(a.id)"
                        >
                            <template #append>
                                <div v-if="delete_candidate === a.id" class="d-flex align-center ga-1">
                                    <span class="text-body-2">{{ t('AbtretungDialog.list.deleteConfirm') }}</span>
                                    <v-btn size="small" variant="flat" color="error" :loading="deleting" :disabled="!!busy" @click.stop="remove(a.id)">
                                        {{ t('AbtretungDialog.list.yes') }}
                                    </v-btn>
                                    <v-btn size="small" variant="text" :disabled="deleting" @click.stop="delete_candidate = null">
                                        {{ t('AbtretungDialog.list.no') }}
                                    </v-btn>
                                </div>
                                <v-btn
                                    v-else
                                    icon="mdi-delete-outline"
                                    size="small"
                                    variant="text"
                                    :title="t('AbtretungDialog.list.delete')"
                                    :aria-label="t('AbtretungDialog.list.delete')"
                                    :disabled="!!busy"
                                    @click.stop="delete_candidate = a.id"
                                />
                            </template>
                        </v-list-item>
                    </v-list>

                    <div class="text-body-2 font-weight-medium mb-2">
                        {{ selected_id === null ? t('AbtretungDialog.creating') : t('AbtretungDialog.editing') }}
                    </div>
                </template>

                <div v-else class="text-body-2 text-medium-emphasis mb-3">{{ t('AbtretungDialog.intro') }}</div>

                <v-alert
                    v-if="!speicherbar && hinweis"
                    type="warning"
                    variant="tonal"
                    density="compact"
                    class="mb-3"
                >
                    {{ t('AbtretungDialog.notSaved.' + hinweis) }}
                </v-alert>

                <v-alert
                    v-if="selected_entry && selected_entry.anderer_kunde"
                    type="warning"
                    variant="tonal"
                    density="compact"
                    icon="mdi-account-switch-outline"
                    class="mb-3"
                >
                    {{ selected_entry.customer_name
                        ? t('AbtretungDialog.otherCustomerName', { name: selected_entry.customer_name })
                        : t('AbtretungDialog.otherCustomer') }}
                </v-alert>

                <v-alert
                    v-if="selected_id === null && vorschlag.aus_gutachten"
                    type="info"
                    variant="tonal"
                    density="compact"
                    icon="mdi-file-pdf-box"
                    class="mb-3"
                >
                    {{ t('AbtretungDialog.fromGutachten') }}
                </v-alert>

                <!-- Der Schlüssel setzt die Felder bei jedem Wechsel des Eintrags neu auf: so greift der Autofokus erneut -->
                <v-row :key="form_key" density="compact" @keydown.enter.prevent="submitPrimary">
                    <v-col cols="12" sm="4">
                        <v-text-field
                            v-model="form.unfalltag"
                            type="date"
                            :max="today"
                            :label="t('AbtretungDialog.fields.unfalltag')"
                            :autofocus="first_empty === 'unfalltag'"
                        />
                    </v-col>
                    <v-col cols="12" sm="8">
                        <v-text-field
                            v-model="form.unfallort"
                            :label="t('AbtretungDialog.fields.unfallort')"
                            :autofocus="first_empty === 'unfallort'"
                            maxlength="200"
                        />
                    </v-col>
                    <v-col cols="12" sm="8">
                        <v-text-field
                            v-model="form.unfallgegner"
                            :label="t('AbtretungDialog.fields.unfallgegner')"
                            :autofocus="first_empty === 'unfallgegner'"
                            maxlength="200"
                        />
                    </v-col>
                    <v-col cols="12" sm="4">
                        <v-text-field
                            v-model="form.kennzeichen_gegner"
                            :label="t('AbtretungDialog.fields.kennzeichen_gegner')"
                            :autofocus="first_empty === 'kennzeichen_gegner'"
                            maxlength="20"
                        />
                    </v-col>
                    <v-col cols="12" sm="8">
                        <v-text-field
                            v-model="form.versicherung"
                            :label="t('AbtretungDialog.fields.versicherung')"
                            :autofocus="first_empty === 'versicherung'"
                            maxlength="200"
                        />
                    </v-col>
                    <v-col cols="12" sm="4">
                        <v-text-field
                            v-model="form.versicherungsnummer"
                            :label="t('AbtretungDialog.fields.versicherungsnummer')"
                            :autofocus="first_empty === 'versicherungsnummer'"
                            maxlength="60"
                        />
                    </v-col>
                    <v-col cols="12" sm="6">
                        <v-text-field
                            v-model="form.schadennummer"
                            :label="t('AbtretungDialog.fields.schadennummer')"
                            :autofocus="first_empty === 'schadennummer'"
                            maxlength="60"
                        />
                    </v-col>
                    <v-col cols="12" sm="6">
                        <v-text-field
                            v-model="form.gutachtennummer"
                            :label="t('AbtretungDialog.fields.gutachtennummer')"
                            :autofocus="first_empty === 'gutachtennummer'"
                            maxlength="60"
                        />
                    </v-col>
                    <v-col cols="12">
                        <v-switch
                            v-model="form.vorsteuerabzug"
                            :label="t('AbtretungDialog.fields.vorsteuerabzug')"
                            color="primary"
                            density="compact"
                            hide-details
                        />
                    </v-col>
                </v-row>
            </template>

            <div class="d-flex align-center ga-2 mt-4">
                <v-spacer />
                <v-btn variant="text" :disabled="working" @click="emit('update:modelValue', false)">
                    {{ t('AbtretungDialog.cancel') }}
                </v-btn>
                <v-btn
                    v-if="speicherbar"
                    variant="text"
                    color="primary"
                    prepend-icon="mdi-content-save-outline"
                    :loading="busy === 'save'"
                    :disabled="!ready || deleting || (!!busy && busy !== 'save')"
                    @click="save"
                >
                    {{ t('AbtretungDialog.save') }}
                </v-btn>
                <v-btn
                    :variant="printer ? 'tonal' : 'flat'"
                    color="primary"
                    prepend-icon="mdi-file-pdf-box"
                    :loading="busy === 'pdf'"
                    :disabled="!ready || deleting || (!!busy && busy !== 'pdf')"
                    @click="createPdf"
                >
                    {{ t('AbtretungDialog.pdf') }}
                </v-btn>
                <v-btn
                    v-if="printer"
                    variant="flat"
                    color="primary"
                    prepend-icon="mdi-printer"
                    :title="printer.printer_description"
                    :loading="busy === 'print'"
                    :disabled="!ready || deleting || (!!busy && busy !== 'print')"
                    @click="print"
                >
                    {{ t('AbtretungDialog.print') }}
                </v-btn>
            </div>
        </section-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { lxcarsStore } from '@/features/lxcars/stores/lxcars.store.js'
import * as alerts from '@/core/utils/alerts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    /** ID des Auftrags */
    oeId: { type: [Number, String], default: null },
    /** Auftragsnummer und Kunde: Kopfzeile des Dialogs und Dateiname des PDFs */
    ordnumber: { type: String, default: '' },
    customerName: { type: String, default: '' },
    /** Im Auftrag gewählter Drucker ({id, printer_description}); ohne ihn gibt es nur das PDF */
    printer: { type: Object, default: null },
})

const emit = defineEmits(['update:modelValue'])

const { t, locale } = useI18n()
const carsStore = lxcarsStore()

// Reihenfolge wie im Formular — das erste leere Feld bekommt den Fokus
const TEXT_FIELDS = ['unfalltag', 'unfallort', 'unfallgegner', 'kennzeichen_gegner', 'versicherung', 'versicherungsnummer', 'schadennummer', 'gutachtennummer']

function formFrom(source) {
    return {
        ...Object.fromEntries(TEXT_FIELDS.map(f => [f, source?.[f] || ''])),
        vorsteuerabzug: !!source?.vorsteuerabzug,
    }
}

// Abtretungserklärungen des Fahrzeugs (neueste zuerst) und der Vorschlag für eine neue
const car_abtretungen_lxcars = ref([])
const vorschlag = ref({})
const kennzeichen = ref('')
const speicherbar = ref(true)
const hinweis = ref('')

// Gewählter Eintrag (null = neue Abtretungserklärung) und seine Angaben im Formular
const selected_id = ref(null)
const form = ref(formFrom(null))
const form_key = ref(0)
const first_empty = ref('')

// Ungespeicherte Eingaben je Eintrag (Schlüssel: ID, 'neu' für die neue
// Abtretungserklärung) — der Wechsel in der Liste verwirft so nichts
const drafts = new Map()
const draftKey = (id) => (id === null ? 'neu' : id)

const delete_candidate = ref(null)
const deleting = ref(false)
const loading = ref(false)
const loadError = ref('')
const busy = ref('')   // '' | 'save' | 'pdf' | 'print'
// Läuft gerade Speichern, Ausgabe oder Löschen? Solange bleibt der Dialog offen
// (kein Esc, kein Klick daneben) und es startet kein zweiter Vorgang.
const working = computed(() => !!busy.value || deleting.value)

const selected_entry = computed(() => (
    selected_id.value === null ? null : car_abtretungen_lxcars.value.find(a => a.id === selected_id.value) || null
))

const ready = computed(() => !loading.value && !loadError.value)
const subtitle = computed(() => [props.ordnumber, props.customerName, kennzeichen.value].filter(Boolean).join(' · '))

// Ein Unfall liegt nie in der Zukunft
const today = computed(() => {
    const d = new Date()
    return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10)
})

function formatDate(value) {
    if (!value) return ''
    // Reines Datum als Ortszeit lesen, sonst rutscht es je nach Zeitzone einen Tag
    const d = new Date(String(value).length === 10 ? value + 'T00:00:00' : value)
    return isNaN(d.getTime()) ? '' : d.toLocaleDateString(locale.value, { day: '2-digit', month: '2-digit', year: 'numeric' })
}

function isThisOrder(a) {
    return a.oe_id !== null && Number(a.oe_id) === Number(props.oeId)
}

function entryTitle(a) {
    return [
        a.unfalltag ? t('AbtretungDialog.list.accident', { date: formatDate(a.unfalltag) }) : t('AbtretungDialog.list.noAccidentDate'),
        a.unfallgegner,
        a.versicherung,
    ].filter(Boolean).join(' · ')
}

function entrySubtitle(a) {
    return [
        t('AbtretungDialog.list.created', { date: formatDate(a.itime) }),
        isThisOrder(a) ? t('AbtretungDialog.list.thisOrder') : (a.ordnumber ? t('AbtretungDialog.list.order', { number: a.ordnumber }) : ''),
        a.anderer_kunde ? a.customer_name : '',
        a.schadennummer ? t('AbtretungDialog.list.claim', { number: a.schadennummer }) : '',
        a.employee_name,
    ].filter(Boolean).join(' · ')
}

function applyData(data) {
    car_abtretungen_lxcars.value = Array.isArray(data.car_abtretungen_lxcars) ? data.car_abtretungen_lxcars : []
    vorschlag.value = data.vorschlag || {}
    kennzeichen.value = data.kennzeichen || ''
    speicherbar.value = !!data.speicherbar
    hinweis.value = data.hinweis || ''
}

/**
 * Zeigt einen Eintrag (oder mit null die neue Abtretungserklärung) im
 * Formular: den ungespeicherten Entwurf, falls es einen gibt, sonst die
 * gespeicherten Angaben bzw. den Vorschlag.
 */
function show(id) {
    const entry = id === null ? null : car_abtretungen_lxcars.value.find(a => a.id === id)
    selected_id.value = entry ? entry.id : null
    form.value = drafts.get(draftKey(selected_id.value)) || formFrom(entry || vorschlag.value)
    first_empty.value = TEXT_FIELDS.find(f => !form.value[f]) || ''
    delete_candidate.value = null
    form_key.value++
}

/** Wechsel in der Liste: die Eingaben des bisherigen Eintrags bleiben als Entwurf stehen */
function select(id) {
    if (working.value || id === selected_id.value) return
    drafts.set(draftKey(selected_id.value), form.value)
    show(id)
}

watch(() => props.modelValue, async (open) => {
    if (!open || !props.oeId) return
    loading.value = true
    loadError.value = ''
    busy.value = ''
    deleting.value = false
    drafts.clear()
    try {
        applyData(await carsStore.getAbtretungserklaerungen(props.oeId))
        // Vorgewählt: der (jüngste) Eintrag aus diesem Auftrag, sonst das neue Formular
        const own = car_abtretungen_lxcars.value.find(isThisOrder)
        show(own ? own.id : null)
    } catch (e) {
        console.error('Fehler beim Laden der Abtretungserklärungen:', e)
        loadError.value = t('AbtretungDialog.loadError')
    } finally {
        loading.value = false
    }
}, { immediate: true })

async function remove(id) {
    if (working.value) return
    try {
        deleting.value = true
        await carsStore.deleteAbtretungserklaerung(props.oeId, id)
        car_abtretungen_lxcars.value = car_abtretungen_lxcars.value.filter(a => a.id !== id)
        drafts.delete(id)
        delete_candidate.value = null
        // War der gelöschte Eintrag im Formular, geht es mit der neuen Abtretungserklärung weiter
        if (selected_id.value === id) show(null)
    } catch (e) {
        console.error('Fehler beim Löschen der Abtretungserklärung:', e)
        alerts.error(t('AbtretungDialog.deleteError'))
    } finally {
        deleting.value = false
    }
}

/**
 * Ausgabe gescheitert. Trägt der Fehler eine ID, sind die Angaben schon
 * gespeichert: der Eintrag wird gewählt (ein zweiter Versuch ändert ihn,
 * statt einen weiteren anzulegen) und die Liste aufgefrischt — das Formular
 * bleibt, wie es ist.
 */
async function outputFailed(e, message) {
    const saved = e?.id != null
    alerts.error(saved ? message + ' ' + t('AbtretungDialog.savedAnyway') : message)
    if (saved) await afterSaved(e.id)
}

/**
 * Die Angaben im Formular sind unter dieser ID gespeichert: Eintrag wählen
 * und die Liste auffrischen — das Formular bleibt, wie es ist.
 */
async function afterSaved(id) {
    drafts.delete(draftKey(selected_id.value))
    selected_id.value = id
    try {
        applyData(await carsStore.getAbtretungserklaerungen(props.oeId))
    } catch (reloadError) {
        console.error('Fehler beim Auffrischen der Abtretungserklärungen:', reloadError)
    }
}

/** Nur speichern, ohne Formular: der Dialog bleibt offen, der Eintrag steht danach in der Liste */
async function save() {
    if (!ready.value || working.value || !speicherbar.value) return
    try {
        busy.value = 'save'
        const { id } = await carsStore.saveAbtretungserklaerung(props.oeId, selected_id.value, form.value)
        await afterSaved(id)
        alerts.success(t('AbtretungDialog.saved'))
    } catch (e) {
        console.error('Fehler beim Speichern der Abtretungserklärung:', e)
        alerts.error(t('AbtretungDialog.saveError'))
    } finally {
        busy.value = ''
    }
}

function pdfFilename() {
    const sanitize = (s) => String(s)
        .replace(/[\\/:*?"<>|]/g, '')
        .replace(/\s+/g, '-')
        .replace(/-+/g, '-')
        .replace(/^-|-$/g, '')
    let filename = [sanitize(t('AbtretungDialog.title')), sanitize(props.ordnumber)].filter(Boolean).join('-')
    const name = sanitize(props.customerName)
    if (name) filename += '--' + name
    return filename + '.pdf'
}

async function createPdf() {
    if (!ready.value || working.value) return
    let blobUrl = null
    try {
        busy.value = 'pdf'
        blobUrl = await carsStore.createAbtretungserklaerung(props.oeId, selected_id.value, form.value)
        const link = document.createElement('a')
        link.href = blobUrl
        link.download = pdfFilename()
        document.body.appendChild(link)
        link.click()
        document.body.removeChild(link)
        emit('update:modelValue', false)
    } catch (e) {
        console.error('Fehler bei der Abtretungserklärung:', e)
        await outputFailed(e, t('AbtretungDialog.pdfError'))
    } finally {
        if (blobUrl) setTimeout(() => URL.revokeObjectURL(blobUrl), 10000)
        busy.value = ''
    }
}

async function print() {
    if (!ready.value || working.value || !props.printer) return
    try {
        busy.value = 'print'
        await carsStore.createAbtretungserklaerung(props.oeId, selected_id.value, form.value, props.printer.id)
        alerts.success(t('AbtretungDialog.printSuccess', { name: props.printer.printer_description }))
        emit('update:modelValue', false)
    } catch (e) {
        console.error('Fehler beim Drucken der Abtretungserklärung:', e)
        await outputFailed(e, t('AbtretungDialog.printError'))
    } finally {
        busy.value = ''
    }
}

// Eingabetaste: drucken, wenn ein Drucker gewählt ist, sonst PDF
function submitPrimary() {
    if (props.printer) print()
    else createPdf()
}
</script>

<style scoped>
/* Liste der bisherigen Abtretungserklärungen: gerahmt, bei vielen Einträgen mit eigenem Rollbalken */
.abtretung-list {
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    max-height: 15rem;
    overflow-y: auto;
    margin-bottom: var(--oserp-gap-lg);
    padding: var(--oserp-gap-xs);
}
</style>
