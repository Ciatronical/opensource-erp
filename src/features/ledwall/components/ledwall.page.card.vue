<!-- src/features/ledwall/components/ledwall.page.card.vue -->
<!--
    Eine Seite der LED-Anzeige als Karte: oben die Vorschau (das Bild, das im
    ersten Augenblick auf der Anzeige steht), darunter Name, Zeitplan, Rahmen
    und die Bereiche der Seite nebeneinander.

    Die Karte arbeitet auf einer Kopie der Seite aus dem Store (ledwall_page).
    Jede Eingabe wird nach kurzer Pause von selbst gespeichert; danach kommt
    die neue Vorschau. Der Store wird bei jedem Speichern vom Backend ersetzt —
    solange hier noch Eingaben warten, übernimmt die Karte daraus nur die IDs
    neuer Bereiche, damit das Tippen nicht überschrieben wird.
-->
<template>
    <section-card :title="title" icon="mdi-page-layout-body" class="ledwall-page" :class="{ 'ledwall-page--inactive': !ledwall_page.active }">
        <template #actions>
            <v-chip v-if="playing" size="small" color="success" variant="tonal">
                <v-icon start size="small">mdi-play-circle-outline</v-icon>{{ t('LedwallView.page.playing') }}
            </v-chip>
            <v-chip v-if="preview.seconds" size="small" variant="tonal" :title="t('LedwallView.page.durationHint')">
                <v-icon start size="small">mdi-timer-outline</v-icon>{{ t('LedwallView.page.duration', { n: Math.round(preview.seconds) }) }}
            </v-chip>
            <v-switch v-model="ledwall_page.active" :label="t('LedwallView.page.active')" color="primary" density="compact" hide-details class="ledwall-page__switch" @update:model-value="changed" />
            <v-btn icon="mdi-play-box-outline" size="small" variant="text" :loading="testing" :disabled="!preview.seconds" :title="t('LedwallView.page.test')" @click="test" />
            <v-btn icon="mdi-content-copy" size="small" variant="text" :title="t('LedwallView.page.copy')" @click="copy" />
            <v-btn icon="mdi-arrow-up" size="small" variant="text" :disabled="index === 0" :title="t('LedwallView.page.up')" @click="emit('move', -1)" />
            <v-btn icon="mdi-arrow-down" size="small" variant="text" :disabled="index === count - 1" :title="t('LedwallView.page.down')" @click="emit('move', 1)" />
            <v-btn icon="mdi-delete-outline" size="small" variant="text" color="error" :title="t('LedwallView.page.delete')" @click="remove" />
        </template>

        <div class="ledwall-page__screen" :style="{ aspectRatio: device.width + ' / ' + device.height }">
            <img v-if="preview.image" :src="preview.image" :alt="t('LedwallView.page.previewAlt', { n: index + 1 })" />
            <span v-else class="ledwall-page__screen-note">{{ preview_error || t('LedwallView.page.empty') }}</span>
        </div>
        <v-progress-linear v-if="preview_loading" indeterminate height="2" color="primary" />
        <p v-if="preview_error && preview.image" class="ledwall-page__error">{{ preview_error }}</p>

        <div class="ledwall-page__row">
            <v-text-field v-model="ledwall_page.name" :label="t('LedwallView.page.name')" :placeholder="t('LedwallView.page.namePlaceholder')" class="ledwall-page__name" @update:model-value="changed" />
            <v-btn size="small" :variant="open === 'schedule' ? 'tonal' : 'text'" :color="scheduled ? 'primary' : undefined" @click="open = open === 'schedule' ? '' : 'schedule'">
                <v-icon start size="small">mdi-calendar-clock</v-icon>{{ t(scheduled ? 'LedwallView.schedule.limited' : 'LedwallView.schedule.always') }}
            </v-btn>
            <v-btn size="small" :variant="open === 'border' ? 'tonal' : 'text'" :color="ledwall_page.border !== 'none' ? 'primary' : undefined" @click="open = open === 'border' ? '' : 'border'">
                <v-icon start size="small">mdi-border-outside</v-icon>{{ t('LedwallView.border.button', { name: t('LedwallView.border.' + ledwall_page.border) }) }}
            </v-btn>
            <v-btn size="small" variant="text" :title="t('LedwallView.area.addHint')" @click="addArea">
                <v-icon start size="small">mdi-table-column-plus-after</v-icon>{{ t('LedwallView.area.add') }}
            </v-btn>
        </div>

        <!-- Zeitplan -->
        <div v-if="open === 'schedule'" class="ledwall-page__panel">
            <p class="ledwall-page__hint">{{ t('LedwallView.schedule.hint') }}</p>
            <div class="ledwall-page__row">
                <v-chip-group :model-value="weekday_indexes" multiple color="primary" @update:model-value="setWeekdays">
                    <v-chip v-for="(name, day) in weekday_names" :key="day" :value="day" size="small" variant="outlined">{{ name }}</v-chip>
                </v-chip-group>
            </div>
            <div class="ledwall-page__row">
                <v-text-field v-model="ledwall_page.time_from" type="time" :label="t('LedwallView.schedule.timeFrom')" clearable class="ledwall-page__time" @update:model-value="changed" />
                <v-text-field v-model="ledwall_page.time_to" type="time" :label="t('LedwallView.schedule.timeTo')" clearable class="ledwall-page__time" @update:model-value="changed" />
                <v-text-field v-model="ledwall_page.date_from" type="date" :label="t('LedwallView.schedule.dateFrom')" clearable class="ledwall-page__date" @update:model-value="changed" />
                <v-text-field v-model="ledwall_page.date_to" type="date" :label="t('LedwallView.schedule.dateTo')" clearable class="ledwall-page__date" @update:model-value="changed" />
            </div>
        </div>

        <!-- Rahmen -->
        <div v-if="open === 'border'" class="ledwall-page__panel">
            <div class="ledwall-page__row">
                <v-chip-group v-model="ledwall_page.border" mandatory color="primary" @update:model-value="changed">
                    <v-chip v-for="entry in borders" :key="entry" :value="entry" size="small" variant="outlined">{{ t('LedwallView.border.' + entry) }}</v-chip>
                </v-chip-group>
                <template v-if="ledwall_page.border !== 'none'">
                    <ledwall-color-field v-model="ledwall_page.border_color" :label="t('LedwallView.border.color')" @update:model-value="changed" />
                    <ledwall-color-field v-model="ledwall_page.border_color2" clearable fallback="#ff0000" :label="t('LedwallView.border.color2')" @update:model-value="changed" />
                    <v-text-field
                        v-model="ledwall_page.border_width"
                        type="number"
                        min="1"
                        :max="border_width_max"
                        :label="t('LedwallView.border.width')"
                        :suffix="t('LedwallView.pixelUnit')"
                        class="ledwall-page__time"
                        @update:model-value="changed"
                    />
                    <v-slider
                        v-if="ledwall_page.border !== 'static'"
                        v-model="ledwall_page.border_speed"
                        :min="speed_min"
                        :max="speed_max"
                        step="1"
                        show-ticks="always"
                        tick-size="2"
                        color="primary"
                        density="compact"
                        hide-details
                        prepend-icon="mdi-tortoise"
                        append-icon="mdi-rabbit"
                        class="ledwall-page__speed"
                        :title="t('LedwallView.border.speed')"
                        :aria-label="t('LedwallView.border.speed')"
                        @update:model-value="changed"
                    />
                </template>
            </div>
        </div>

        <!-- Bereiche von links nach rechts -->
        <div class="ledwall-page__areas">
            <ledwall-area-editor
                v-for="(ledwall_area, area_index) in ledwall_page.ledwall_areas"
                :key="area_index"
                :area="ledwall_area"
                :device="device"
                :index="area_index"
                :count="ledwall_page.ledwall_areas.length"
                :shared="ledwall_page.ledwall_areas.length > 1 || ledwall_page.border !== 'none'"
                @change="changed"
                @move="step => moveArea(area_index, step)"
                @remove="removeArea(area_index)"
            />
        </div>
    </section-card>
</template>

<script setup>
import { ref, reactive, computed, watch, toRaw, onMounted, onBeforeUnmount } from 'vue'
import { useI18n } from 'vue-i18n'
import Swal from 'sweetalert2'
import SectionCard from '@/core/components/layout/section-card.vue'
import LedwallAreaEditor from '@/features/ledwall/components/ledwall.area.editor.vue'
import LedwallColorField from '@/features/ledwall/components/ledwall.color.field.vue'
import { success, error as errorToast } from '@/core/utils/toasts'
import { ledwallStore } from '@/features/ledwall/stores/ledwall.store'
import { borders, newArea, speed_min, speed_max, hold_seconds_max, border_width_max } from '@/features/ledwall/constants/ledwall.constants'

const props = defineProps({
    // Seite aus dem Store (Zeile aus ledwall_pages mit ledwall_areas)
    page: { type: Object, required: true },
    // Anzeige (id, width, height)
    device: { type: Object, required: true },
    // Stelle der Seite in der Abspielreihenfolge und Zahl der Seiten
    index: { type: Number, required: true },
    count: { type: Number, required: true },
    // Die Seite läuft gerade auf der Anzeige
    playing: { type: Boolean, default: false },
})
const emit = defineEmits(['move', 'sent'])
const { t, te, locale } = useI18n()
const store = ledwallStore()

// config
const saveDelay = 700 // ms nach der letzten Eingabe bis zum Speichern

/**
 * Kopie einer Seite aus dem Store; Uhrzeiten ohne Sekunden, wie sie das Zeitfeld des Browsers zeigt
 *
 * @param {Object} page - Seite aus dem Store
 * @returns {Object} Arbeitskopie
 */
function copyOf(page) {
    const copy = JSON.parse(JSON.stringify(toRaw(page)))
    copy.time_from = String(copy.time_from || '').slice(0, 5) || null
    copy.time_to = String(copy.time_to || '').slice(0, 5) || null
    return copy
}

const ledwall_page = reactive(copyOf(props.page))
const open = ref('') // aufgeklapptes Feld: '' | 'schedule' | 'border'

const title = computed(() => t('LedwallView.page.title', { n: props.index + 1 }) + (ledwall_page.name ? ' · ' + ledwall_page.name : ''))
const scheduled = computed(() => ledwall_page.weekdays !== '1111111' || !!(ledwall_page.time_from || ledwall_page.time_to || ledwall_page.date_from || ledwall_page.date_to))

// Wochentage Montag bis Sonntag in der Sprache des Benutzers (der 5. Januar 2026 ist ein Montag)
const weekday_names = computed(() => Array.from({ length: 7 }, (_, day) => new Intl.DateTimeFormat(locale.value, { weekday: 'short' }).format(new Date(2026, 0, 5 + day))))
const weekday_indexes = computed(() => [...ledwall_page.weekdays].map((flag, day) => (flag === '1' ? day : -1)).filter(day => day >= 0))

function setWeekdays(days) {
    ledwall_page.weekdays = Array.from({ length: 7 }, (_, day) => (days.includes(day) ? '1' : '0')).join('')
    changed()
}

// ── Speichern ──
let timer = null
let dirty = false

/** Nach einer Eingabe: (verzögert) speichern */
function changed() {
    dirty = true
    clearTimeout(timer)
    timer = setTimeout(save, saveDelay)
}

/**
 * Was von der Seite gespeichert wird (Zahlen bereinigt)
 *
 * @returns {Object} Parameter für saveLedwallPage
 */
function payload() {
    const number = (value, min, max) => {
        const parsed = parseInt(value, 10)
        return Number.isFinite(parsed) && parsed >= min ? Math.min(parsed, max) : null
    }
    const several = ledwall_page.ledwall_areas.length > 1
    return {
        ...toRaw(ledwall_page),
        border_width: number(ledwall_page.border_width, 1, border_width_max) ?? 6,
        ledwall_areas: ledwall_page.ledwall_areas.map(ledwall_area => ({
            ...toRaw(ledwall_area),
            // Ein einzelner Bereich füllt die Anzeige
            width: several ? number(ledwall_area.width, 8, props.device.width) : null,
            font_size: number(ledwall_area.font_size, 6, props.device.height),
            hold_seconds: number(ledwall_area.hold_seconds, 1, hold_seconds_max) ?? 1,
        })),
    }
}

/** Speichert die Seite, wenn Eingaben warten; danach die Vorschau erneuern */
async function save() {
    clearTimeout(timer)
    timer = null
    if (!dirty) return
    dirty = false
    try {
        await store.mutate('saveLedwallPage', payload())
        if (!dirty) loadPreview()
    } catch (e) {
        fail(e)
    }
}

// Der Store wurde ersetzt: ohne wartende Eingaben den Stand übernehmen, sonst nur die IDs neuer Bereiche
watch(() => props.page, fresh => {
    if (!dirty && !timer) {
        Object.assign(ledwall_page, copyOf(fresh))
        return
    }
    fresh.ledwall_areas.forEach((ledwall_area, area_index) => {
        const mine = ledwall_page.ledwall_areas[area_index]
        if (mine && !mine.id) mine.id = ledwall_area.id
    })
})

// ── Bereiche ──
function addArea() {
    ledwall_page.ledwall_areas.push(newArea())
    changed()
}

function removeArea(area_index) {
    ledwall_page.ledwall_areas.splice(area_index, 1)
    changed()
}

function moveArea(area_index, step) {
    const [ledwall_area] = ledwall_page.ledwall_areas.splice(area_index, 1)
    ledwall_page.ledwall_areas.splice(area_index + step, 0, ledwall_area)
    changed()
}

// ── Vorschau ──
const preview = ref({ image: '', seconds: 0 })
const preview_loading = ref(false)
const preview_error = ref('')
let preview_request = 0

/** Angaben, mit denen das Backend Wochentage und Countdown in der Sprache des Benutzers setzt */
const renderContext = () => ({
    locale: locale.value,
    labels: Object.fromEntries(['day', 'hour', 'minute', 'second'].map(unit => [unit, t('LedwallView.countdownUnits.' + unit)])),
})

/** Holt die Vorschau der gespeicherten Seite; überholte Antworten werden verworfen */
async function loadPreview() {
    const request = ++preview_request
    preview_loading.value = true
    try {
        const result = await store.call('getLedwallPreview', { ledwall_device_id: props.device.id, ledwall_page_id: ledwall_page.id, ...renderContext() })
        if (request !== preview_request) return
        preview.value = result.seconds ? result : { image: '', seconds: 0 }
        preview_error.value = ''
    } catch (e) {
        if (request !== preview_request) return
        preview_error.value = message(e)
    } finally {
        if (request === preview_request) preview_loading.value = false
    }
}

// ── Aktionen der Seite ──
const testing = ref(false)

/** Zeigt nur diese Seite auf der Anzeige, zum Ausprobieren */
async function test() {
    testing.value = true
    try {
        await store.flush()
        await store.mutate('sendLedwall', { ledwall_device_id: props.device.id, ledwall_page_id: ledwall_page.id, ...renderContext() })
        success(t('LedwallView.page.tested'))
        emit('sent')
    } catch (e) {
        fail(e)
    } finally {
        testing.value = false
    }
}

async function copy() {
    try {
        await store.flush()
        await store.mutate('copyLedwallPage', { id: ledwall_page.id })
    } catch (e) {
        fail(e)
    }
}

async function remove() {
    const answer = await Swal.fire({
        icon: 'warning',
        title: t('LedwallView.page.deleteTitle', { n: props.index + 1 }),
        showCancelButton: true,
        confirmButtonText: t('LedwallView.page.delete'),
        cancelButtonText: t('LedwallView.cancel'),
    })
    if (!answer.isConfirmed) return
    clearTimeout(timer)
    timer = null
    dirty = false
    try {
        await store.mutate('deleteLedwallPage', { id: ledwall_page.id })
    } catch (e) {
        fail(e)
    }
}

const message = e => (e.code && te('LedwallView.errors.' + e.code) ? t('LedwallView.errors.' + e.code) : e.message)
const fail = e => errorToast(message(e))

// Wartende Eingaben auf Zuruf sofort speichern (vor dem Senden, Kopieren, Verlassen der Seite)
const flusher = () => {
    if (timer) save()
}

onMounted(() => {
    store.flushers.add(flusher)
    loadPreview()
})

onBeforeUnmount(() => {
    store.flushers.delete(flusher)
    flusher()
})

defineExpose({ loadPreview })
</script>

<style scoped>
.ledwall-page--inactive .ledwall-page__screen {
    opacity: 0.35;
}

/* Die Fläche der Anzeige: schwarz wie die ausgeschalteten Leuchtpunkte, im Seitenverhältnis der Anzeige */
.ledwall-page__screen {
    display: flex;
    align-items: center;
    justify-content: center;
    width: 100%;
    background: #000;
    border-radius: var(--oserp-radius-sm);
    overflow: hidden;
}

.ledwall-page__screen img {
    display: block;
    width: 100%;
    height: 100%;
}

.ledwall-page__screen-note {
    color: #bbb;
    padding: var(--oserp-gap-sm);
    text-align: center;
}

.ledwall-page__error {
    color: rgb(var(--v-theme-error));
    margin: var(--oserp-gap-xs) 0 0;
}

.ledwall-page__row {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap-sm);
}

.ledwall-page__panel {
    margin-top: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
}

.ledwall-page__hint {
    color: var(--oserp-text-muted);
    margin: 0;
}

.ledwall-page__name {
    flex: 1 1 16em;
}

.ledwall-page__time {
    flex: 0 0 9em;
}

.ledwall-page__date {
    flex: 0 0 11.5em;
}

.ledwall-page__speed {
    flex: 0 1 16em;
    min-width: 12em;
}

.ledwall-page__switch {
    flex: 0 0 auto;
}

.ledwall-page__areas {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap);
}
</style>
