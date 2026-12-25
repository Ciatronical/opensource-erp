<!-- src/core/views/config/tabs/phone-holidays.config.vue -->
<!--
    Firmenkonfiguration → Telefon → Feiertage.

    Oben steht in einem Satz, ob heute Feiertag ist oder wann der nächste kommt.
    Darunter alle Tage als Kacheln: gesetzliche Feiertage des Bundeslands,
    weitere freie Tage (Heiligabend, Silvester …) und eigene Tage der Firma.
    Ein Klick schaltet einen Tag ein oder aus; eigene Tage lassen sich
    anlegen, ändern und löschen. An den eingeschalteten Tagen gelten die
    Weiterleitungen mit „Feiertage".

    Was ein Feiertag ist, rechnet die Datenbank (getHolidays). Das Bundesland
    steht im Feld darüber (holiday_region, vom Rahmen gespeichert); dieser
    Baustein liest es nur und zeigt die Vorschau dazu. Jede Änderung hier — und
    das gespeicherte Bundesland — gibt über usePhoneHolidays ein Signal, damit
    die Weiterleitung sich neu lädt.
-->
<template>
    <div class="phone-holidays">
        <v-progress-linear v-if="loading" indeterminate color="primary" />

        <!-- Nichts geladen: Verbindung weg, oder die Datenbank kennt die Feiertage noch nicht (vor dem Update) -->
        <div v-else-if="failed" class="phone-holidays__empty" role="alert">
            <v-icon size="40">mdi-calendar-remove-outline</v-icon>
            <p>{{ t('ConfigView.phoneHolidays.loadFailed') }}</p>
            <v-btn variant="tonal" prepend-icon="mdi-refresh" @click="retry">{{ t('ConfigView.retry') }}</v-btn>
        </div>

        <template v-else>
            <!-- Eine große Information -->
            <div class="phone-holidays__head" :class="{ 'phone-holidays__head--today': !!payload.today }" role="status">
                <v-icon size="28">{{ payload.today ? 'mdi-calendar-star' : 'mdi-calendar-month-outline' }}</v-icon>
                <span class="phone-holidays__head-text">{{ headline }}</span>
            </div>

            <p class="phone-holidays__note">{{ t('ConfigView.phoneHolidays.tilesHint') }}</p>
            <p v-if="regionNote" class="phone-holidays__note phone-holidays__note--attention">
                <v-icon size="small">mdi-information-outline</v-icon>
                {{ regionNote }}
            </p>

            <section v-if="legalRules.length" class="phone-holidays__group" role="group" aria-labelledby="phone-holidays-legal">
                <h3 id="phone-holidays-legal" class="phone-holidays__title">{{ legalTitle }}</h3>
                <div class="phone-holidays__tiles">
                    <div v-for="rule in legalRules" :key="rule.id" class="phone-holidays__tile" :class="{ 'phone-holidays__tile--on': rule.active }">
                        <button type="button" class="phone-holidays__toggle" :aria-pressed="rule.active" @click="toggle(rule)">
                            <v-icon size="small">{{ rule.active ? 'mdi-checkbox-marked' : 'mdi-checkbox-blank-outline' }}</v-icon>
                            <span class="phone-holidays__text">
                                <span class="phone-holidays__name">{{ nameOf(rule) }}</span>
                                <span class="phone-holidays__date">{{ dateOf(rule) }}</span>
                            </span>
                        </button>
                    </div>
                </div>
            </section>

            <section v-if="otherRules.length" class="phone-holidays__group" role="group" aria-labelledby="phone-holidays-other">
                <h3 id="phone-holidays-other" class="phone-holidays__title">{{ t('ConfigView.phoneHolidays.groupOther') }}</h3>
                <div class="phone-holidays__tiles">
                    <div v-for="rule in otherRules" :key="rule.id" class="phone-holidays__tile" :class="{ 'phone-holidays__tile--on': rule.active }">
                        <button type="button" class="phone-holidays__toggle" :aria-pressed="rule.active" @click="toggle(rule)">
                            <v-icon size="small">{{ rule.active ? 'mdi-checkbox-marked' : 'mdi-checkbox-blank-outline' }}</v-icon>
                            <span class="phone-holidays__text">
                                <span class="phone-holidays__name">{{ nameOf(rule) }}</span>
                                <span class="phone-holidays__date">{{ dateOf(rule) }}</span>
                            </span>
                        </button>
                    </div>
                </div>
            </section>

            <section class="phone-holidays__group" role="group" aria-labelledby="phone-holidays-own">
                <h3 id="phone-holidays-own" class="phone-holidays__title">{{ t('ConfigView.phoneHolidays.groupOwn') }}</h3>
                <div class="phone-holidays__tiles">
                    <div v-for="rule in ownRules" :key="rule.id" class="phone-holidays__tile" :class="{ 'phone-holidays__tile--on': rule.active }">
                        <button type="button" class="phone-holidays__toggle" :aria-pressed="rule.active" @click="toggle(rule)">
                            <v-icon size="small">{{ rule.active ? 'mdi-checkbox-marked' : 'mdi-checkbox-blank-outline' }}</v-icon>
                            <span class="phone-holidays__text">
                                <span class="phone-holidays__name">{{ nameOf(rule) }}</span>
                                <span class="phone-holidays__date">{{ dateOf(rule) }}</span>
                            </span>
                        </button>
                        <span class="phone-holidays__tools">
                            <v-btn icon="mdi-pencil-outline" variant="text" size="x-small" :title="t('ConfigView.phoneHolidays.edit')" :aria-label="t('ConfigView.phoneHolidays.edit')" @click="openDialog(rule)" />
                            <v-btn icon="mdi-delete-outline" variant="text" size="x-small" color="error" :title="t('delete')" :aria-label="t('delete')" @click="remove(rule)" />
                        </span>
                    </div>
                    <button type="button" class="phone-holidays__add" @click="openDialog()">
                        <v-icon size="small">mdi-plus</v-icon>
                        {{ t('ConfigView.phoneHolidays.addOwn') }}
                    </button>
                </div>
            </section>
        </template>

        <v-dialog v-model="dialogOpen" max-width="460">
            <v-card v-if="form" prepend-icon="mdi-calendar-star" :title="form.id ? t('ConfigView.phoneHolidays.editTitle') : t('ConfigView.phoneHolidays.addTitle')">
                <v-card-text class="phone-holidays__form">
                    <v-text-field
                        v-model="form.name"
                        :label="t('ConfigView.phoneHolidays.ownName')"
                        :placeholder="t('ConfigView.phoneHolidays.ownNamePlaceholder')"
                        :error-messages="touched && errors.name ? [errors.name] : []"
                        maxlength="60"
                        variant="outlined"
                        density="comfortable"
                        autofocus
                        @keydown.enter.prevent="save"
                    />
                    <div class="phone-holidays__pair">
                        <v-select v-model="form.day" :items="dayItems" :label="t('ConfigView.phoneHolidays.ownDay')" variant="outlined" density="comfortable" hide-details />
                        <v-select v-model="form.month" :items="monthItems" :label="t('ConfigView.phoneHolidays.ownMonth')" variant="outlined" density="comfortable" hide-details />
                    </div>
                    <div v-if="touched && errors.day" class="phone-holidays__error">{{ errors.day }}</div>
                    <div v-else-if="leapOnly" class="phone-holidays__hint">{{ t('ConfigView.phoneHolidays.leapOnly') }}</div>

                    <v-switch v-model="form.every_year" :label="t('ConfigView.phoneHolidays.everyYear')" color="primary" density="compact" hide-details inset />
                    <v-text-field
                        v-if="!form.every_year"
                        v-model.number="form.only_year"
                        :label="t('ConfigView.phoneHolidays.ownYear')"
                        :error-messages="touched && errors.year ? [errors.year] : []"
                        :min="yearMin"
                        :max="yearMax"
                        type="number"
                        variant="outlined"
                        density="comfortable"
                        class="phone-holidays__year"
                        @keydown.enter.prevent="save"
                    />
                    <div class="phone-holidays__hint">
                        <v-icon size="small">mdi-information-outline</v-icon>
                        {{ t('ConfigView.phoneHolidays.ownDayHint') }}
                    </div>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="dialogOpen = false">{{ t('cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="saving" @click="save">{{ t('save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { usePhoneHolidays } from '@/core/composables/usePhoneHolidays.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const props = defineProps({
    /** Tabelle defaults_oserp — nur lesen (holiday_region) */
    crmDefaults: { type: Object, required: true },
})

const { t, te, locale } = useI18n()
const store = oserpStore()
const { changed, holidayName, todayName } = usePhoneHolidays()

const payload = ref(null)
const loading = ref(true)
const failed = ref(false)
const dialogOpen = ref(false)
const saving = ref(false)
const touched = ref(false)
const form = ref(null)

/** Zähler gegen überholte Antworten: gilt nur der jeweils letzte Aufruf */
let requestCount = 0

async function call(action, data = {}) {
    const response = await axios.post('/api/oserp_config/', { action, ...data })
    if (!response.data.success) throw new Error(response.data.text)
    return response.data.payload || {}
}

async function load() {
    const current = ++requestCount
    try {
        const result = await call('getHolidays', { region: props.crmDefaults.holiday_region || '' })
        if (current !== requestCount) return
        payload.value = { regions: [], rules: [], region_auto: null, region: null, today: null, today_key: null, ...result }
        failed.value = false
    } catch (e) {
        if (current !== requestCount) return
        console.warn('Feiertage laden fehlgeschlagen:', e)
        // Schon Geladenes bleibt stehen; nur ohne Daten tritt der Hinweis an die Stelle der Kacheln
        if (payload.value) toasts.error(t('ConfigView.phoneHolidays.reloadFailed'))
        else failed.value = true
    } finally {
        if (current === requestCount) loading.value = false
    }
}

function retry() {
    loading.value = true
    return load()
}

onMounted(load)
// Die Vorschau folgt der Auswahl des Bundeslands, noch bevor sie gespeichert ist
watch(() => props.crmDefaults.holiday_region, load)
// Für die Telefonanlage zählt erst die gespeicherte Auswahl. Der Rahmen legt sie nach dem
// Speichern im Store ab: Dann stimmen „Heute ist Feiertag" hier und „gilt gerade" in der
// Weiterleitung neu.
watch(() => store.session?.company_config?.defaults_oserp?.holiday_region ?? '', async () => {
    await load()
    changed()
})

// ── Anzeige ──────────────────────────────────────────────────────────

const rules = computed(() => payload.value?.rules || [])
const ownRules = computed(() => rules.value.filter(rule => rule.own))
const legalRules = computed(() => rules.value.filter(rule => rule.legal && !rule.own))
const otherRules = computed(() => rules.value.filter(rule => !rule.legal && !rule.own))

/** Name eines mitgelieferten Bundeslands in der Sprache der Oberfläche */
function regionName(code) {
    if (te(`ConfigView.phoneHolidays.regions.${code}`)) return t(`ConfigView.phoneHolidays.regions.${code}`)
    return (payload.value?.regions || []).find(region => region.code === code)?.name || code
}

/** Mitgelieferte Feiertage in der Sprache der Oberfläche, eigene Tage wie angelegt */
const nameOf = rule => holidayName(rule.name, rule.own ? null : rule.key)

/** JJJJ-MM-TT als „Mo., 25.12.2026", ohne Zeitzonenversatz */
function formatDay(day) {
    const [year, month, date] = day.split('-').map(Number)
    return new Intl.DateTimeFormat(locale.value, { weekday: 'short', day: '2-digit', month: '2-digit', year: 'numeric' }).format(new Date(year, month - 1, date))
}

const dateOf = rule => rule.next_day ? formatDay(rule.next_day) : t('ConfigView.phoneHolidays.noDate')

const headline = computed(() => {
    if (payload.value.today) {
        return t('ConfigView.phoneHolidays.today', { name: todayName(payload.value.today, payload.value.today_key) })
    }
    const next = rules.value.find(rule => rule.active && rule.next_day)
    return next
        ? t('ConfigView.phoneHolidays.next', { date: formatDay(next.next_day), name: nameOf(next) })
        : t('ConfigView.phoneHolidays.nextNone')
})

const legalTitle = computed(() => payload.value.region && payload.value.region !== 'none'
    ? t('ConfigView.phoneHolidays.groupLegal', { region: regionName(payload.value.region) })
    : t('ConfigView.phoneHolidays.groupLegalNationwide'))

/** Ruhiger Hinweis, wenn das Bundesland offen ist oder nur eigene Tage gelten */
const regionNote = computed(() => {
    if (payload.value.region === 'none') return t('ConfigView.phoneHolidays.noteNone')
    if (!payload.value.region_auto && !props.crmDefaults.holiday_region) return t('ConfigView.phoneHolidays.noteNoRegion')
    return ''
})

// ── Ein- und ausschalten ─────────────────────────────────────────────

async function toggle(rule) {
    const active = !rule.active
    // Sofort umschalten; schlägt es fehl, wird zurückgesetzt
    rule.active = active
    try {
        await call('setHolidayActive', { id: rule.id, active })
        // Kopfzeile (heutiger/nächster Feiertag) still nachziehen
        await load()
        changed()
    } catch (e) {
        console.error('Feiertag umschalten fehlgeschlagen:', e)
        rule.active = !active
        toasts.error(errorText(e, 'toggleFailed'))
    }
}

/** Fehlercode der API (steht in Error.message) → Text, sonst der allgemeine */
function errorText(e, fallback) {
    return te(`ConfigView.phoneHolidays.errors.${e?.message}`) ? t(`ConfigView.phoneHolidays.errors.${e.message}`) : t(`ConfigView.phoneHolidays.${fallback}`)
}

// ── Eigener Tag ──────────────────────────────────────────────────────

const currentYear = new Date().getFullYear()

const dayItems = Array.from({ length: 31 }, (_, index) => index + 1)

/** Monatsnamen in der Sprache der Oberfläche */
const monthItems = computed(() => {
    const format = new Intl.DateTimeFormat(locale.value, { month: 'long' })
    return Array.from({ length: 12 }, (_, index) => ({ value: index + 1, title: format.format(new Date(2024, index, 1)) }))
})

// Beim Bearbeiten eines älteren Tags bleibt das gespeicherte Jahr zulässig
const yearMin = computed(() => Math.min(currentYear, Number.isInteger(form.value?.stored_year) ? form.value.stored_year : currentYear))
const yearMax = currentYear + 10

/** Tage des Monats; ohne festes Jahr zählt der Februar mit 29 */
function daysInMonth(month, year) {
    return new Date(year ?? 2024, month, 0).getDate()
}

const errors = computed(() => {
    const f = form.value
    const year = f.every_year ? null : f.only_year
    const yearInvalid = !f.every_year && !(Number.isInteger(year) && year >= yearMin.value && year <= yearMax)
    return {
        name: f.name.trim() && f.name.trim().length <= 60 ? '' : t('ConfigView.phoneHolidays.nameRequired'),
        year: yearInvalid ? t('ConfigView.phoneHolidays.yearInvalid', { from: yearMin.value, to: yearMax }) : '',
        day: !yearInvalid && f.day > daysInMonth(f.month, year) ? t('ConfigView.phoneHolidays.dayInvalid') : '',
    }
})

/** 29.02. jedes Jahr: gilt nur in Schaltjahren */
const leapOnly = computed(() => form.value.day === 29 && form.value.month === 2 && form.value.every_year)

function openDialog(rule = null) {
    form.value = {
        id: rule?.id || null,
        name: rule?.name || '',
        day: rule?.day || 1,
        month: rule?.month || 1,
        every_year: !rule?.only_year,
        only_year: rule?.only_year || currentYear,
        stored_year: rule?.only_year || null,
    }
    touched.value = false
    dialogOpen.value = true
}

async function save() {
    touched.value = true
    if (saving.value || Object.values(errors.value).some(Boolean)) return
    saving.value = true
    try {
        const f = form.value
        await call('saveHoliday', {
            id: f.id || undefined,
            name: f.name.trim(),
            month: f.month,
            day: f.day,
            only_year: f.every_year ? null : f.only_year,
        })
        await load()
        changed()
        dialogOpen.value = false
        toasts.success(t('ConfigView.phoneHolidays.saved'))
    } catch (e) {
        console.error('Eigenen Tag speichern fehlgeschlagen:', e)
        toasts.error(errorText(e, 'saveFailed'))
    } finally {
        saving.value = false
    }
}

async function remove(rule) {
    const answer = await alerts.question(
        t('ConfigView.phoneHolidays.deleteConfirm', { name: rule.name }),
        t('ConfigView.phoneHolidays.deleteTitle'),
        t('delete'),
        t('cancel')
    )
    if (!answer.isConfirmed) return
    try {
        await call('deleteHoliday', { id: rule.id })
        await load()
        changed()
        toasts.success(t('ConfigView.phoneHolidays.deleted'))
    } catch (e) {
        console.error('Eigenen Tag löschen fehlgeschlagen:', e)
        toasts.error(errorText(e, 'deleteFailed'))
    }
}
</script>

<style scoped>
.phone-holidays {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
}

/* ── Kopfzeile ── */
.phone-holidays__head {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    color: var(--oserp-text-muted);
}

.phone-holidays__head--today {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-faint);
    color: var(--oserp-primary-strong);
}

.phone-holidays__head-text {
    font-size: 1.125rem;
    font-weight: 600;
    color: rgb(var(--v-theme-on-surface));
}

.phone-holidays__note {
    margin: 0;
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.phone-holidays__note--attention {
    color: rgb(var(--v-theme-warning));
}

/* ── Gruppen und Kacheln ── */
.phone-holidays__group {
    margin-top: var(--oserp-gap);
}

.phone-holidays__title {
    margin: 0 0 var(--oserp-gap-sm);
    font-size: 0.8125rem;
    font-weight: 600;
    color: var(--oserp-text-muted);
}

.phone-holidays__tiles {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(11rem, 1fr));
    gap: var(--oserp-gap-sm);
}

.phone-holidays__tile {
    display: flex;
    align-items: stretch;
    min-width: 0;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
}

.phone-holidays__tile--on {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-faint);
}

.phone-holidays__toggle {
    display: flex;
    flex: 1 1 auto;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    min-width: 0;
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 0;
    border-radius: var(--oserp-radius);
    background: none;
    font: inherit;
    text-align: left;
    color: inherit;
    cursor: pointer;
}

.phone-holidays__tile--on .phone-holidays__toggle .v-icon {
    color: var(--oserp-primary);
}

.phone-holidays__toggle:focus-visible,
.phone-holidays__add:focus-visible {
    outline: 2px solid var(--oserp-primary);
    outline-offset: 2px;
}

.phone-holidays__text {
    display: flex;
    flex-direction: column;
    min-width: 0;
}

.phone-holidays__name {
    font-weight: 600;
    overflow-wrap: anywhere;
}

.phone-holidays__date {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.phone-holidays__tools {
    display: flex;
    flex: 0 0 auto;
    flex-direction: column;
    justify-content: center;
    padding-right: var(--oserp-gap-xs);
}

.phone-holidays__add {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: var(--oserp-gap-xs);
    min-height: 3.5rem;
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 1px dashed var(--oserp-border);
    border-radius: var(--oserp-radius);
    background: none;
    font: inherit;
    color: var(--oserp-text-muted);
    cursor: pointer;
}

.phone-holidays__add:hover {
    border-color: var(--oserp-primary);
    color: var(--oserp-primary-strong);
}

.phone-holidays__empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-lg);
    color: var(--oserp-text-muted);
    text-align: center;
}

.phone-holidays__empty p {
    margin: 0;
}

/* ── Dialog ── */
.phone-holidays__form {
    /* Platz für die Beschriftung im Rahmen des ersten Felds */
    padding-top: var(--oserp-gap) !important;
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
}

.phone-holidays__pair {
    display: grid;
    grid-template-columns: 1fr 2fr;
    gap: var(--oserp-gap);
}

.phone-holidays__hint,
.phone-holidays__error {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.phone-holidays__hint .v-icon {
    vertical-align: text-bottom;
}

.phone-holidays__error {
    color: rgb(var(--v-theme-error));
}

.phone-holidays__year {
    max-width: 12rem;
}
</style>
