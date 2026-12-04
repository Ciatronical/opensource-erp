<!-- src/core/views/customer-vendor/tabs/vendor-part-sync.panel.vue -->
<!--
    Artikelabgleich am Lieferanten (Reiter „Belegabruf", unter dem Belegabruf):
    ein Knopf startet im Backend den Läufer, der Preise, Verfügbarkeit und
    Artikelangaben beim Lieferanten abholt und in parts / parts_ext übernimmt.
    Der Läufer arbeitet als eigener Prozess; diese Karte fragt den Stand ab,
    solange er läuft.

    Die Artikelliste und das Protokoll eines Laufs zeigt ein Dialog
    (vendor-part-sync-log.dialog.vue): „Protokoll anzeigen" am Stand des
    Laufs und an jedem früheren Lauf; die Shop-Übersicht öffnet denselben
    Dialog mit einem Klick auf den Lauf.

    Probelauf: Änderungen nur ermitteln, nichts schreiben.
    Debug: ausführliches Protokoll.
    Begrenzung: nur die ersten N Artikel abrufen (leer = alle).
    Aufschlag: Verkaufspreis = gelieferter Einkaufspreis + Prozent; mit
    „Zufällig" je Artikel um ± die angegebene Spanne gestreut (je Artikel fest).
    Preiskurve: statt des festen Aufschlags einer, der sich nach dem
    Einkaufspreis richtet — hoch bei günstigen Artikeln, niedrig bei teuren.
    Die Kurven samt Rechenbeispielen kommen aus der Datenbank
    (vendor_part_sync_curves); gerechnet wird nur dort.
    Psychologische Preise: Bruttopreis auf eine Endung mit 8 (11,98 statt 12,01).
    Preisdatei: Excel/CSV des Lieferanten, geht mit dem Start an das Backend;
    das Abrufprogramm entscheidet anhand von Lieferant und Datei, was zu tun ist.
    Zeitfenster und Pause: wann und in welchem Takt im Portal des Lieferanten
    abgerufen wird; außerhalb des Fensters ruht der Lauf. Liegt das Ende vor dem
    Beginn, reicht das Fenster über Mitternacht.
    Abruf-Optionen: als was der Portalpreis gilt, was als verfügbar zählt und ob
    die Bezeichnung mitkommt. Alles zusammen geht als fetch_settings an das
    Backend und von dort an das Abrufprogramm, wo es vor dessen eigener
    Konfiguration geht; Vorgabe für den nächsten Lauf ist der letzte.
-->
<template>
    <section-card :title="t('VendorPartSync.title')" icon="mdi-database-sync-outline">
        <template #actions>
            <v-btn v-if="running" size="small" variant="tonal" color="error" prepend-icon="mdi-stop" :loading="cancelling" :disabled="sync?.cancel_requested" @click="cancelRun">
                {{ t('VendorPartSync.cancel') }}
            </v-btn>
            <v-btn v-else size="small" variant="tonal" color="primary" prepend-icon="mdi-cloud-sync-outline" :loading="starting" :disabled="!configured" @click="startRun">
                {{ t('VendorPartSync.start') }}
            </v-btn>
        </template>

        <v-alert v-if="loaded && !configured" type="info" variant="tonal" density="compact" class="vps-block">
            {{ t('VendorPartSync.notConfigured') }}
        </v-alert>
        <v-alert v-else-if="loaded && partsCount === 0" type="warning" variant="tonal" density="compact" class="vps-block">
            {{ t('VendorPartSync.noParts') }}
        </v-alert>

        <!-- Vorgaben für den nächsten Lauf -->
        <div class="vps-options">
            <v-switch v-model="options.dry_run" :label="t('VendorPartSync.dryRun')" color="primary" density="compact" hide-details :disabled="running" />
            <v-switch v-model="options.debug" :label="t('VendorPartSync.debug')" color="primary" density="compact" hide-details :disabled="running" />
            <v-text-field
                v-model="options.limit"
                type="number"
                min="0"
                :label="t('VendorPartSync.limit')"
                :placeholder="t('VendorPartSync.limitAll')"
                persistent-placeholder
                clearable
                class="vps-limit"
                :disabled="running"
                :rules="[limitRule]"
            />
        </div>
        <div class="vps-hint">{{ t('VendorPartSync.optionsHint') }}</div>

        <!-- Preisbildung -->
        <div class="vps-options vps-block">
            <v-select
                v-model="options.markup_curve_id"
                :items="curveItems"
                :label="t('VendorPartSync.curve')"
                class="vps-select"
                :disabled="running"
            />
            <!-- Kurven anlegen und ändern; geht auch während eines Laufs -->
            <v-btn size="small" variant="text" prepend-icon="mdi-pencil-outline" @click="curvesOpen = true">
                {{ t('VendorPartSync.curvesEdit') }}
            </v-btn>
            <v-text-field
                v-if="!selectedCurve"
                v-model="options.markup_percent"
                type="number"
                step="0.1"
                suffix="%"
                :label="t('VendorPartSync.markup')"
                :placeholder="t('VendorPartSync.markupNone')"
                persistent-placeholder
                clearable
                class="vps-limit"
                :disabled="running"
                :rules="[percentRule]"
            />
            <v-switch v-model="options.random" :label="t('VendorPartSync.random')" color="primary" density="compact" hide-details :disabled="running || !hasPricing" />
            <v-text-field
                v-if="options.random"
                v-model="options.markup_random_percent"
                type="number"
                min="0"
                step="0.1"
                prefix="±"
                suffix="%"
                :label="t('VendorPartSync.randomRange')"
                class="vps-limit"
                :disabled="running || !hasPricing"
                :rules="[rangeRule]"
            />
            <v-switch v-model="options.psychological_prices" :label="t('VendorPartSync.psychological')" color="primary" density="compact" hide-details :disabled="running" />
        </div>
        <div class="vps-hint">{{ t('VendorPartSync.pricingHint') }}</div>
        <div class="vps-hint">{{ t('VendorPartSync.curveHint') }}</div>

        <!-- Gewählte Preiskurve: kaufmännische Absicht und Rechenbeispiele aus der Datenbank -->
        <div v-if="selectedCurve" class="vps-block vps-curve">
            <div>{{ selectedCurve.description }}</div>
            <v-table density="compact" class="vps-block">
                <tbody>
                    <tr>
                        <th>{{ t('VendorPartSync.field_lastcost') }}</th>
                        <td v-for="beispiel in selectedCurve.examples" :key="beispiel.cost" class="text-right">{{ money(beispiel.cost) }}</td>
                    </tr>
                    <tr>
                        <th>{{ t('VendorPartSync.markup') }}</th>
                        <td v-for="beispiel in selectedCurve.examples" :key="beispiel.cost" class="text-right">{{ n(Number(beispiel.percent), { maximumFractionDigits: 1 }) }} %</td>
                    </tr>
                    <tr>
                        <th>{{ t('VendorPartSync.field_sellprice') }}</th>
                        <td v-for="beispiel in selectedCurve.examples" :key="beispiel.cost" class="text-right">{{ money(beispiel.price) }}</td>
                    </tr>
                </tbody>
            </v-table>
        </div>

        <!-- Preisdatei des Lieferanten -->
        <v-file-input
            v-model="priceFile"
            :label="t('VendorPartSync.file')"
            :hint="t('VendorPartSync.fileHint')"
            persistent-hint
            accept=".xlsx,.xls,.ods,.csv,.txt,.dat,.001,.002,.003,.004,.005,.006,.007,.008,.009"
            prepend-icon="mdi-file-table-outline"
            variant="outlined"
            density="compact"
            clearable
            class="vps-block vps-file"
            :disabled="running"
        />

        <!-- Zeitfenster und Takt des Abrufs im Portal -->
        <div class="vps-options vps-block">
            <v-switch v-model="options.active_hours" :label="t('VendorPartSync.window')" color="primary" density="compact" hide-details :disabled="running" />
            <v-chip-group v-model="options.active_days" multiple column filter selected-class="text-primary" :disabled="running || !options.active_hours">
                <v-chip v-for="day in weekdays" :key="day.value" :value="day.value" size="small" variant="outlined">{{ day.title }}</v-chip>
            </v-chip-group>
            <v-text-field
                v-model="options.active_from"
                type="time"
                :label="t('VendorPartSync.windowFrom')"
                class="vps-time"
                :disabled="running || !options.active_hours"
                :rules="[windowRule]"
            />
            <v-text-field
                v-model="options.active_to"
                type="time"
                :label="t('VendorPartSync.windowTo')"
                class="vps-time"
                :disabled="running || !options.active_hours"
                :rules="[windowRule]"
            />
        </div>
        <div v-if="options.active_hours && !options.active_days.length" class="vps-hint text-error">{{ t('VendorPartSync.windowDaysInvalid') }}</div>
        <div class="vps-options vps-block">
            <v-text-field
                v-model="options.delay_min_s"
                type="number"
                min="0"
                suffix="s"
                :label="t('VendorPartSync.delayMin')"
                class="vps-time"
                :disabled="running"
                :rules="[rangeRule]"
            />
            <v-text-field
                v-model="options.delay_max_s"
                type="number"
                min="0"
                suffix="s"
                :label="t('VendorPartSync.delayMax')"
                class="vps-time"
                :disabled="running"
                :rules="[rangeRule, delayMaxRule]"
            />
        </div>
        <div class="vps-hint">{{ t('VendorPartSync.paceHint') }}</div>

        <!-- Was der Abruf liefert -->
        <div class="vps-options vps-block">
            <v-select v-model="options.price_field" :items="priceFieldItems" :label="t('VendorPartSync.priceField')" class="vps-select" :disabled="running" />
            <v-select v-model="options.available_when" :items="availableWhenItems" :label="t('VendorPartSync.availableWhen')" class="vps-select" :disabled="running" />
            <v-select v-model="options.update_description" :items="updateDescriptionItems" :label="t('VendorPartSync.updateDescription')" class="vps-select" :disabled="running" />
        </div>
        <div class="vps-hint">{{ t('VendorPartSync.fetchHint') }}</div>

        <!-- Stand des laufenden bzw. letzten Laufs -->
        <div v-if="sync" class="vps-status">
            <div class="vps-status__head">
                <v-chip size="small" variant="tonal" :color="statusColor(sync.status)" :prepend-icon="statusIcon(sync.status)">
                    {{ statusText(sync) }}
                </v-chip>
                <v-chip v-if="sync.dry_run" size="small" variant="outlined">{{ t('VendorPartSync.dryRun') }}</v-chip>
                <v-chip v-if="sync.debug" size="small" variant="outlined">{{ t('VendorPartSync.debug') }}</v-chip>
                <v-chip v-if="sync.part_limit" size="small" variant="outlined">{{ t('VendorPartSync.limited', { n: sync.part_limit }) }}</v-chip>
                <v-chip v-if="sync.markup_curve" size="small" variant="outlined" prepend-icon="mdi-chart-bell-curve-cumulative">
                    {{ t('VendorPartSync.curveUsed', { name: sync.markup_curve }) }}<template v-if="sync.markup_random_percent"> ± {{ percent(sync.markup_random_percent) }}</template>
                </v-chip>
                <v-chip v-else-if="sync.markup_percent !== null && sync.markup_percent !== undefined" size="small" variant="outlined">
                    {{ t('VendorPartSync.markupUsed', { p: percent(sync.markup_percent) }) }}<template v-if="sync.markup_random_percent"> ± {{ percent(sync.markup_random_percent) }}</template>
                </v-chip>
                <v-chip v-if="sync.psychological_prices" size="small" variant="outlined">{{ t('VendorPartSync.psychological') }}</v-chip>
                <v-chip v-if="sync.input_name" size="small" variant="outlined" prepend-icon="mdi-file-table-outline">{{ sync.input_name }}</v-chip>
                <span class="vps-muted">{{ runTimes }}</span>
            </div>

            <v-progress-linear
                v-if="running"
                :model-value="progress"
                :indeterminate="!sync.parts_total"
                color="primary"
                height="8"
                rounded
                class="vps-block"
            />
            <div v-if="running || sync.parts_done" class="vps-muted">
                {{ t('VendorPartSync.progress', { done: sync.parts_done, total: sync.parts_total || '?' }) }}
            </div>

            <div v-if="messageText" class="vps-message">{{ messageText }}</div>

            <div class="vps-counts">
                <span><strong>{{ sync.parts_updated }}</strong> {{ sync.dry_run ? t('VendorPartSync.wouldChange') : t('VendorPartSync.changed') }}</span>
                <span><strong>{{ sync.parts_unchanged }}</strong> {{ t('VendorPartSync.unchanged') }}</span>
                <span :class="{ 'text-warning': sync.parts_unknown > 0 }"><strong>{{ sync.parts_unknown }}</strong> {{ t('VendorPartSync.unknown') }}</span>
                <span :class="{ 'text-error': sync.parts_error > 0 }"><strong>{{ sync.parts_error }}</strong> {{ t('VendorPartSync.errors') }}</span>
            </div>

            <v-alert v-if="sync.dry_run && sync.status === 'done'" type="info" variant="tonal" density="compact" class="vps-block">
                {{ t('VendorPartSync.dryRunDone') }}
            </v-alert>

            <!-- Hängengeblieben: letzte Ausgabe des Läufers -->
            <pre v-if="output.length" class="vps-log">{{ output.join('\n') }}</pre>

            <!-- Artikelliste und Protokoll des Laufs stehen nicht mehr in der Karte,
                 sondern im Dialog (vendor-part-sync-log.dialog.vue) — derselbe, den die
                 Shop-Übersicht mit einem Klick auf den Lauf öffnet. Der Verweis hier
                 erreicht ihn auch ohne Shop-Erweiterung -->
            <v-btn size="small" variant="text" prepend-icon="mdi-text-box-search-outline" class="vps-block" @click="showLog(sync.id)">
                {{ t('VendorPartSync.logShow') }}
            </v-btn>
        </div>
        <div v-else-if="loaded" class="vps-muted">{{ t('VendorPartSync.never') }}</div>

        <!-- Frühere Läufe -->
        <div v-if="history.length > 1" class="vps-block">
            <div class="vps-subtitle">{{ t('VendorPartSync.history') }}</div>
            <v-table density="compact">
                <tbody>
                    <tr v-for="run in history.slice(1)" :key="run.id">
                        <td class="text-no-wrap">{{ formatDateTime(run.started_at) }}</td>
                        <td>
                            <v-chip size="x-small" variant="tonal" :color="statusColor(run.status)">{{ t('VendorPartSync.status_' + run.status) }}</v-chip>
                            <v-chip v-if="run.dry_run" size="x-small" variant="outlined" class="ml-1">{{ t('VendorPartSync.dryRun') }}</v-chip>
                        </td>
                        <td>{{ t('VendorPartSync.historyCounts', { done: run.parts_done, updated: run.parts_updated, unknown: run.parts_unknown, errors: run.parts_error }) }}</td>
                        <td>{{ run.employee_name }}</td>
                        <td class="text-right">
                            <v-btn size="x-small" variant="text" prepend-icon="mdi-text-box-search-outline" @click="showLog(run.id)">
                                {{ t('VendorPartSync.log') }}
                            </v-btn>
                        </td>
                    </tr>
                </tbody>
            </v-table>
        </div>

        <vendor-part-sync-curves-dialog
            v-model="curvesOpen"
            :curves="curves"
            :curve-id="Number(options.markup_curve_id) || 0"
            @saved="load"
        />
        <vendor-part-sync-log-dialog v-model="logOpen" :sync-id="logSyncId" />
    </section-card>
</template>

<script setup>
import { ref, computed, watch, onMounted, onBeforeUnmount } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { useVendorPartSync } from '@/core/composables/useVendorPartSync.js'
import * as alerts from '@/core/utils/alerts.js'
import VendorPartSyncCurvesDialog from './vendor-part-sync-curves.dialog.vue'
import VendorPartSyncLogDialog from './vendor-part-sync-log.dialog.vue'

const props = defineProps({
    vendorId:   { type: Number, required: true },
    vendorName: { type: String, default: '' },
})

const { t, te, n, d, locale } = useI18n()
const api = useVendorPartSync()

// Abfrageabstand, solange ein Lauf arbeitet
const POLL_MS = 2000
// Artikel je Seite in der Liste der geänderten, unbekannten und fehlerhaften Artikel

const loaded = ref(false)
const configured = ref(false)
const partsCount = ref(0)
const sync = ref(null)
// Anzahl je Ergebnis, wie sie in der Liste stehen
// '' = alle, sonst updated, unchanged, unknown oder error
const history = ref([])
const output = ref([])
const starting = ref(false)
const cancelling = ref(false)
// Preiskurven zur Auswahl (id, name, description, examples), aus getVendorPartSync
const curves = ref([])
// Dialog „Preiskurven bearbeiten"
const curvesOpen = ref(false)
const options = ref({
    dry_run: true, debug: false, limit: null, markup_percent: null, random: false, markup_random_percent: 1, psychological_prices: false,
    // 0 = fester Aufschlag (markup_percent), sonst die Preiskurve
    markup_curve_id: 0,
    // Abruf im Portal: dieselben Vorgaben wie im Abrufprogramm
    active_hours: true, active_days: [1, 2, 3, 4, 5], active_from: '07:00', active_to: '18:00', delay_min_s: 5, delay_max_s: 15,
    // '' = Vorgabe des Abrufprogramms
    price_field: '', available_when: '', update_description: '',
})
const priceFile = ref(null)
// Vorgaben nur einmal aus dem letzten Lauf übernehmen, danach gilt die Eingabe
let optionsPrefilled = false

let timer = null

// resting: der Lauf arbeitet nicht, ist aber unterwegs — er ruht außerhalb seines Zeitfensters
const running = computed(() => ['queued', 'running', 'resting'].includes(sync.value?.status))
const progress = computed(() => sync.value?.parts_total ? Math.min(100, 100 * sync.value.parts_done / sync.value.parts_total) : 0)

// Bekannte Kennungen des Backends (STALLED) übersetzt, alles andere wörtlich
const messageText = computed(() => {
    const message = sync.value?.message || ''
    if (!message) return ''
    return te('VendorPartSync.msg_' + message) ? t('VendorPartSync.msg_' + message) : message
})

const runTimes = computed(() => {
    if (!sync.value) return ''
    const teile = [formatDateTime(sync.value.started_at || sync.value.itime)]
    if (sync.value.finished_at) teile.push(t('VendorPartSync.duration', { d: duration(sync.value.started_at || sync.value.itime, sync.value.finished_at) }))
    if (sync.value.employee_name) teile.push(sync.value.employee_name)
    return teile.join(' · ')
})

const hasMarkup = computed(() => options.value.markup_percent !== null && options.value.markup_percent !== '' && isFinite(Number(options.value.markup_percent)))

const curveItems = computed(() => [
    { value: 0, title: t('VendorPartSync.curveNone') },
    ...curves.value.map((kurve) => ({ value: kurve.id, title: kurve.name })),
])
const selectedCurve = computed(() => curves.value.find((kurve) => kurve.id === options.value.markup_curve_id) || null)
// Der Verkaufspreis wird gebildet: über eine Kurve oder den festen Aufschlag
const hasPricing = computed(() => !!selectedCurve.value || hasMarkup.value)

function percentRule(value) {
    return value === null || value === '' || isFinite(Number(value)) || t('VendorPartSync.percentInvalid')
}
function rangeRule(value) {
    return (value !== null && value !== '' && isFinite(Number(value)) && Number(value) >= 0) || t('VendorPartSync.rangeInvalid')
}
function percent(value) {
    return n(Number(value), { maximumFractionDigits: 3 }) + ' %'
}

// 1 = Montag … 7 = Sonntag, wie active_days im Abrufprogramm; der 1.1.2024 war ein Montag
const weekdays = computed(() => {
    const format = new Intl.DateTimeFormat(locale.value, { weekday: 'short' })
    return [1, 2, 3, 4, 5, 6, 7].map((day) => ({ value: day, title: format.format(new Date(2024, 0, day)) }))
})

const fetchDefault = computed(() => ({ value: '', title: t('VendorPartSync.fetchDefault') }))
const priceFieldItems = computed(() => [
    fetchDefault.value,
    ...['lastcost', 'sellprice', 'listprice'].map((value) => ({ value, title: t('VendorPartSync.field_' + value) })),
])
const availableWhenItems = computed(() => [
    fetchDefault.value,
    ...['in_stock', 'orderable'].map((value) => ({ value, title: t('VendorPartSync.availableWhen_' + value) })),
])
const updateDescriptionItems = computed(() => [
    fetchDefault.value,
    { value: true, title: t('VendorPartSync.optionYes') },
    { value: false, title: t('VendorPartSync.optionNo') },
])

// Beginn und Ende als HH:MM und verschieden; Ende vor Beginn heißt über Mitternacht
function windowRule() {
    if (!options.value.active_hours) return true
    const { active_from, active_to } = options.value
    const gueltig = [active_from, active_to].every((zeit) => /^\d{2}:\d{2}$/.test(zeit || ''))
    return (gueltig && active_from !== active_to) || t('VendorPartSync.windowInvalid')
}
function delayMaxRule(value) {
    return Number(value) >= Number(options.value.delay_min_s) || t('VendorPartSync.delayMaxInvalid')
}

// Was an das Abrufprogramm geht; ohne die Angaben, die bei dessen Vorgabe bleiben
function fetchSettings() {
    const o = options.value
    const settings = {
        active_hours: o.active_hours,
        active_days: [...o.active_days].sort(),
        active_from: o.active_from,
        active_to: o.active_to,
        delay_min_s: Number(o.delay_min_s),
        delay_max_s: Number(o.delay_max_s),
    }
    for (const key of ['price_field', 'available_when', 'update_description']) {
        if (o[key] !== '') settings[key] = o[key]
    }
    return settings
}

function limitRule(value) {
    return value === null || value === '' || (Number.isInteger(Number(value)) && Number(value) >= 0) || t('VendorPartSync.limitInvalid')
}

function parseTime(d) {
    const x = new Date(String(d || '').replace(' ', 'T'))
    return isNaN(x.getTime()) ? null : x
}
function formatDateTime(d) {
    const x = parseTime(d)
    return x ? x.toLocaleDateString() + ' ' + x.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) : ''
}
function duration(from, to) {
    const a = parseTime(from), b = parseTime(to)
    if (!a || !b) return ''
    const s = Math.max(0, Math.round((b - a) / 1000))
    return s >= 3600 ? `${Math.floor(s / 3600)}:${String(Math.floor(s % 3600 / 60)).padStart(2, '0')} h`
         : s >= 60 ? `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')} min`
         : `${s} s`
}

// Zustand als Text; ruht der Lauf, mit dem Zeitpunkt, an dem er fortsetzt
function statusText(lauf) {
    if (lauf.status === 'resting' && lauf.resting_until) {
        const datum = new Date(String(lauf.resting_until).replace(' ', 'T'))
        if (!isNaN(datum)) return t('VendorPartSync.restingUntil', { time: d(datum, { dateStyle: 'short', timeStyle: 'short' }) })
    }
    return t('VendorPartSync.status_' + lauf.status)
}

function statusColor(status) {
    return { queued: 'info', running: 'info', resting: 'secondary', done: 'success', error: 'error', stalled: 'error', cancelled: 'warning' }[status] || undefined
}
function statusIcon(status) {
    return { queued: 'mdi-timer-sand', running: 'mdi-sync', resting: 'mdi-sleep', done: 'mdi-check', error: 'mdi-alert-circle-outline', stalled: 'mdi-alert-circle-outline', cancelled: 'mdi-stop' }[status] || undefined
}

// Protokoll eines Laufs (Artikelliste, Ausgabe des Läufers): Dialog und der gewählte Lauf
const logOpen = ref(false)
const logSyncId = ref(null)
function showLog(syncId) {
    logSyncId.value = syncId
    logOpen.value = true
}

function money(value) {
    return value === null || value === undefined ? '–' : n(Number(value), { minimumFractionDigits: 2, maximumFractionDigits: 2 })
}

// Nur die jüngste Anfrage zählt: Blättern und das regelmäßige Nachfragen überholen sich sonst
let loadNr = 0

async function load() {
    const nr = ++loadNr
    try {
        const stand = await api.fetchStatus(props.vendorId)
        if (nr !== loadNr) return
        configured.value = !!stand.configured
        partsCount.value = stand.parts_count || 0
        sync.value = stand.sync || null
        history.value = stand.history || []
        output.value = stand.output || []
        curves.value = stand.curves || []
        // Preisbildung des letzten Laufs als Vorgabe für den nächsten
        if (!optionsPrefilled && stand.sync) {
            optionsPrefilled = true
            if (stand.sync.markup_percent !== null && stand.sync.markup_percent !== undefined) {
                options.value.markup_percent = Number(stand.sync.markup_percent)
            }
            if (stand.sync.markup_curve_id) {
                options.value.markup_curve_id = Number(stand.sync.markup_curve_id)
            }
            if (stand.sync.markup_random_percent) {
                options.value.random = true
                options.value.markup_random_percent = Number(stand.sync.markup_random_percent)
            }
            options.value.psychological_prices = !!stand.sync.psychological_prices
            // ebenso Zeitfenster, Pause und Abruf-Optionen
            const settings = stand.sync.fetch_settings || {}
            for (const key of ['active_hours', 'active_days', 'active_from', 'active_to', 'delay_min_s', 'delay_max_s', 'price_field', 'available_when', 'update_description']) {
                if (settings[key] !== undefined && settings[key] !== null) options.value[key] = settings[key]
            }
        }
        loaded.value = true
    } catch (e) {
        stopPolling()
        alerts.error(e.message)
    }
}

function stopPolling() {
    clearTimeout(timer)
    timer = null
}
// Solange ein Lauf arbeitet, regelmäßig nachfragen; danach hört es von selbst auf
function poll() {
    stopPolling()
    timer = setTimeout(async () => {
        await load()
        if (running.value) poll()
    }, POLL_MS)
}

async function startRun() {
    if (limitRule(options.value.limit) !== true || (!selectedCurve.value && percentRule(options.value.markup_percent) !== true)) return
    const streuen = options.value.random && hasPricing.value
    if (streuen && rangeRule(options.value.markup_random_percent) !== true) return
    if (windowRule() !== true || (options.value.active_hours && !options.value.active_days.length)) return
    if (rangeRule(options.value.delay_min_s) !== true || rangeRule(options.value.delay_max_s) !== true || delayMaxRule(options.value.delay_max_s) !== true) return
    const datei = Array.isArray(priceFile.value) ? (priceFile.value[0] || null) : (priceFile.value || null)
    // Ein echter Lauf überschreibt Preise — vorher nachfragen
    if (!options.value.dry_run) {
        const antwort = await alerts.warning(t('VendorPartSync.confirmText', { name: props.vendorName }), t('VendorPartSync.confirmTitle'), t('VendorPartSync.start'), t('VendorPartSync.abort'))
        if (!antwort.isConfirmed) return
    }
    starting.value = true
    try {
        await api.start({
            vendor_id: props.vendorId,
            dry_run: options.value.dry_run,
            debug: options.value.debug,
            limit: Number(options.value.limit) || 0,
            // Mit Preiskurve gilt sie allein, der feste Aufschlag geht nicht mit
            markup_percent: !selectedCurve.value && hasMarkup.value ? Number(options.value.markup_percent) : null,
            markup_curve_id: selectedCurve.value ? selectedCurve.value.id : null,
            markup_random_percent: streuen ? Number(options.value.markup_random_percent) : null,
            psychological_prices: options.value.psychological_prices,
            fetch_settings: fetchSettings(),
        }, datei)
        // Die Datei gehört zu diesem einen Lauf
        priceFile.value = null
        // Im Debug-Lauf soll das Protokoll gleich zu sehen sein
        await load()
        poll()
    } catch (e) {
        alerts.error(te('VendorPartSync.err_' + e.code) ? t('VendorPartSync.err_' + e.code) : e.message)
        await load()
    } finally {
        starting.value = false
    }
}

async function cancelRun() {
    if (!sync.value) return
    cancelling.value = true
    try {
        await api.cancel(sync.value.id)
        await load()
    } catch (e) {
        alerts.error(e.message)
    } finally {
        cancelling.value = false
    }
}

// Anderer Lieferant in derselben Ansicht: Stand neu holen
watch(() => props.vendorId, async () => {
    stopPolling()
    loaded.value = false
    sync.value = null
    optionsPrefilled = false
    priceFile.value = null
    await load()
    if (running.value) poll()
})

onMounted(async () => {
    await load()
    if (running.value) poll()
})
onBeforeUnmount(stopPolling)
</script>

<style scoped>
.vps-block {
    margin-top: var(--oserp-gap);
}
.vps-options {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm) var(--oserp-gap-xl);
}
.vps-limit {
    flex: 0 0 14rem;
}
.vps-time {
    flex: 0 0 9rem;
}
.vps-select {
    flex: 0 0 18rem;
}
.vps-file {
    max-width: 32rem;
}
.vps-curve {
    max-width: 60rem;
    font-size: 0.875rem;
}
.vps-hint,
.vps-muted {
    color: var(--oserp-text-muted);
    font-size: 0.8125rem;
}
.vps-hint {
    margin-top: var(--oserp-gap-xs);
}
.vps-status {
    margin-top: var(--oserp-gap-lg);
    padding-top: var(--oserp-gap);
    border-top: 1px solid var(--oserp-border-soft);
}
.vps-status__head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
}
.vps-message {
    margin-top: var(--oserp-gap-sm);
}
.vps-counts {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs) var(--oserp-gap-lg);
    margin-top: var(--oserp-gap-sm);
}
.vps-subtitle {
    font-weight: var(--oserp-section-title-weight);
    margin-bottom: var(--oserp-gap-xs);
}
.vps-log {
    max-height: 22rem;
    overflow: auto;
    margin-top: var(--oserp-gap-xs);
    padding: var(--oserp-gap-sm);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface-soft);
    font-size: 0.75rem;
    white-space: pre-wrap;
    word-break: break-word;
}
</style>
