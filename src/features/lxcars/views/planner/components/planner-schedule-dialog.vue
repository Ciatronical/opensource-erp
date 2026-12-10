<!-- src/features/lxcars/views/planner/components/planner-schedule-dialog.vue -->
<!--
    Arbeitszeiten je Mechaniker: für jeden Wochentag Firmenstandard, eigene
    Zeiten (Beginn, Ende, Pausen) oder frei. Daraus rechnet der Planer die
    verfügbare Zeit; die Nettostunden gehen zugleich in die Sollstunden des
    Personalmoduls (Urlaub, Leistung).
-->
<template>
    <v-dialog :model-value="modelValue" max-width="840" scrollable @update:model-value="$emit('update:modelValue', $event)">
        <v-card rounded="lg">
            <v-card-title class="d-flex align-center pa-4 pb-2">
                <v-icon color="primary" class="mr-2">mdi-account-clock-outline</v-icon>
                <span class="text-subtitle-1 font-weight-bold">{{ t('PlannerView.schedule.title') }}</span>
                <v-spacer />
                <v-btn icon="mdi-close" variant="text" size="small" :aria-label="t('PlannerView.cancel')" @click="$emit('update:modelValue', false)" />
            </v-card-title>

            <v-card-text class="pt-2">
                <v-select
                    v-model="mechanicId"
                    :items="planner.mechanics"
                    item-title="name"
                    item-value="id"
                    :label="t('PlannerView.mechanic')"
                    variant="outlined"
                    density="compact"
                    hide-details
                    class="mb-3"
                />
                <!-- Farbe des Mechanikers im Planer -->
                <div v-if="mechanicId" class="psd__color mb-3">
                    <span class="psd__color-label">{{ t('PlannerView.schedule.color') }}</span>
                    <button
                        v-for="c in palette"
                        :key="c.color"
                        type="button"
                        class="psd__swatch"
                        :class="{ 'psd__swatch--active': shownColor === c.color, 'psd__swatch--taken': !!c.takenBy }"
                        :style="{ background: c.color }"
                        :title="c.takenBy ? t('PlannerView.schedule.colorTaken', { name: c.takenBy }) : c.color"
                        :aria-label="c.color"
                        @click="color = c.color"
                    >
                        <v-icon v-if="shownColor === c.color" size="16" color="white">mdi-check</v-icon>
                    </button>
                    <label class="psd__swatch psd__swatch--custom" :class="{ 'psd__swatch--active': isCustom }" :style="isCustom ? { background: color } : null" :title="t('PlannerView.schedule.colorCustom')">
                        <v-icon size="16" :color="isCustom ? 'white' : undefined">mdi-eyedropper-variant</v-icon>
                        <input type="color" :value="shownColor" :aria-label="t('PlannerView.schedule.colorCustom')" @input="color = String($event.target.value).toUpperCase()">
                    </label>
                    <v-btn v-if="color" size="small" variant="text" @click="color = ''">{{ t('PlannerView.schedule.colorAuto') }}</v-btn>
                    <span v-else class="psd__muted">{{ t('PlannerView.schedule.colorAutoHint') }}</span>
                </div>
                <div class="psd__muted mb-3">
                    {{ t('PlannerView.schedule.companyDefault', { start: fmtTime(planner.company.start), end: fmtTime(planner.company.end), breaks: companyBreaks || '–' }) }}
                </div>

                <div v-if="mechanicId" class="psd__table">
                    <div class="psd__row psd__row--head">
                        <div>{{ t('PlannerView.schedule.weekday') }}</div>
                        <div>{{ t('PlannerView.schedule.mode') }}</div>
                        <div>{{ t('PlannerView.schedule.start') }}</div>
                        <div>{{ t('PlannerView.schedule.end') }}</div>
                        <div>{{ t('PlannerView.schedule.breaks') }}</div>
                        <div class="text-right">{{ t('PlannerView.schedule.net') }}</div>
                    </div>
                    <template v-for="(d, i) in days" :key="i">
                    <div class="psd__row">
                        <div class="psd__weekday">{{ weekdayNames[i] }}</div>
                        <v-select
                            v-model="d.mode"
                            :items="modes"
                            item-title="label"
                            item-value="value"
                            variant="outlined"
                            density="compact"
                            hide-details
                        />
                        <v-text-field v-model="d.start" type="time" step="300" :disabled="d.mode !== 'own'" variant="outlined" density="compact" hide-details />
                        <v-text-field v-model="d.end" type="time" step="300" :disabled="d.mode !== 'own'" variant="outlined" density="compact" hide-details />
                        <v-text-field
                            v-model="d.breaks"
                            :disabled="d.mode !== 'own'"
                            placeholder="12:00-12:30"
                            variant="outlined"
                            density="compact"
                            hide-details
                        />
                        <div class="psd__net" :class="{ 'psd__net--error': rowError(d) }">
                            {{ rowError(d) ? '!' : fmtDuration(netOf(d, i)) }}
                        </div>
                    </div>
                    <!-- Was im Pausenfeld erkannt wurde: eine ruhige Zeile unter dem Wochentag, nur wenn etwas getippt ist -->
                    <div v-if="breakNotes[i].length" class="psd__notes">
                        <div v-for="(n, k) in breakNotes[i]" :key="k" class="psd__note" :class="'psd__note--' + n.level">{{ n.text }}</div>
                    </div>
                    </template>
                    <div class="psd__row psd__row--sum">
                        <div>{{ t('PlannerView.schedule.week') }}</div>
                        <div /><div /><div /><div />
                        <div class="psd__net">{{ fmtDuration(weekNet) }}</div>
                    </div>
                </div>
                <div class="psd__muted mt-3">{{ t('PlannerView.schedule.hint') }}</div>
                <!-- Wer hat wann die Arbeitszeiten dieses Mechanikers geändert -->
                <planner-changes kind="schedule" :mechanic-id="mechanicId" :active="modelValue" :limit="5" />
                <!-- Wo ein weiterer Mechaniker herkommt: Benutzer der Mechaniker-Gruppe -->
                <div class="psd__muted mt-2">
                    {{ t('PlannerView.manageHint') }}
                    <router-link v-if="oserp.isAdmin()" :to="{ name: 'admin' }">{{ t('PlannerView.manageMechanics') }}</router-link>
                </div>
            </v-card-text>

            <v-card-actions class="px-4 pb-4">
                <v-btn v-if="planner.can_plan" variant="text" :disabled="!mechanicId" @click="reset">{{ t('PlannerView.schedule.reset') }}</v-btn>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('PlannerView.cancel') }}</v-btn>
                <v-btn v-if="planner.can_plan" color="primary" variant="flat" :disabled="!mechanicId || hasError" :loading="saving" @click="save">{{ t('PlannerView.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PlannerChanges from './planner-changes.vue'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { fmtTime, fmtDuration, toMin, parseBreaks, checkBreaks, daySchedule, addDays, weekStart, isoDate, fromIso } from '@/features/lxcars/utils/plannerTime.js'
import { MECHANIC_COLORS } from '@/features/lxcars/utils/plannerMechanics.js'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    mechanic: { type: Number, default: null },
})

const emit = defineEmits(['update:modelValue', 'saved'])

const { t, locale } = useI18n()
const oserp = oserpStore()
const planner = plannerStore()

const mechanicId = ref(null)
const days = ref([])
const saving = ref(false)

// ── Farbe ──────────────────────────────────────────────────────────────────
const color = ref('')   // '' = automatisch aus der Palette
/** die Farbe, die der Mechaniker gerade hat bzw. bekäme */
const shownColor = computed(() => color.value || planner.colorOf(mechanicId.value) || MECHANIC_COLORS[0])
const isCustom = computed(() => !!color.value && !MECHANIC_COLORS.includes(color.value))
const palette = computed(() => MECHANIC_COLORS.map(c => ({
    color: c,
    // schon bei einem anderen Mechaniker in Gebrauch
    takenBy: planner.mechanics.find(m => m.id !== mechanicId.value && m.color === c)?.name || '',
})))

const modes = computed(() => [
    { value: 'default', label: t('PlannerView.schedule.modeDefault') },
    { value: 'own', label: t('PlannerView.schedule.modeOwn') },
    { value: 'off', label: t('PlannerView.schedule.modeOff') },
])

// Eine beliebige Woche ohne Feiertagsbezug als Muster für Mo–So
const sampleMonday = weekStart(isoDate(new Date()))
const weekdayNames = computed(() => Array.from({ length: 7 }, (_, i) =>
    fromIso(addDays(sampleMonday, i)).toLocaleDateString(locale.value, { weekday: 'long' })))

const companyBreaks = computed(() => planner.company.breaks.map(b => fmtTime(b[0]) + '–' + fmtTime(b[1])).join(', '))

/** Was ohne eigenes Modell gilt: Sollstunden aus dem Personalmodul bzw. Firmenstandard */
function fallback(i) {
    return daySchedule(addDays(sampleMonday, i), { company: planner.company, hours: null })
}

function fill(id) {
    const me = planner.mechanics.find(m => m.id === id)
    color.value = me?.ownColor ? me.color : ''
    const model = planner.schedules[id]?.days || []
    const hours = planner.workHours[id] || []
    days.value = Array.from({ length: 7 }, (_, i) => {
        const own = model[i]
        const base = fallback(i)
        const start = fmtTime(base.start)
        const end = fmtTime(base.end)
        const breaks = planner.company.breaks.map(b => fmtTime(b[0]) + '-' + fmtTime(b[1])).join(', ')
        if (own?.off) return { mode: 'off', start, end, breaks }
        if (own?.start) return { mode: 'own', start: own.start, end: own.end, breaks: own.breaks || '' }
        // nur Sollstunden hinterlegt (Personal → Leistung): als eigene Zeiten anbieten
        const h = hours[i]
        if (h !== null && h !== undefined && h !== '') {
            if (!(Number(h) > 0)) return { mode: 'off', start, end, breaks }
            const s = daySchedule(addDays(sampleMonday, i), { company: planner.company, hours })
            return { mode: 'own', start: fmtTime(s.start), end: fmtTime(s.end), breaks: s.breaks.map(b => fmtTime(b[0]) + '-' + fmtTime(b[1])).join(', ') }
        }
        return { mode: 'default', start, end, breaks }
    })
}

function rowError(d) {
    if (d.mode !== 'own') return false
    const a = toMin(d.start)
    const b = toMin(d.end)
    return a === null || b === null || b <= a || checkBreaks(d.breaks).errors.length > 0
}

const BREAK_ERROR_KEYS = { format: 'breaksNotRecognized', time: 'breaksBadTime', order: 'breaksEndBeforeStart', overlap: 'breaksOverlap' }

/** Hinweise zum Pausenfeld je Wochentag: erkannt (neutral), nicht erkannt (Fehler), außerhalb der Arbeitszeit (Hinweis) */
const breakNotes = computed(() => days.value.map((d) => {
    if (d.mode !== 'own' || !(d.breaks || '').trim()) return []
    const { breaks, errors } = checkBreaks(d.breaks)
    const out = []
    if (breaks.length) {
        const total = breaks.reduce((sum, [b0, b1]) => sum + (b1 - b0), 0)
        out.push({ level: 'info', text: t('PlannerView.schedule.breaksRecognized', { list: breaks.map(([b0, b1]) => fmtTime(b0) + '–' + fmtTime(b1)).join(', '), time: fmtDuration(total) }) })
    }
    for (const reason of Object.keys(BREAK_ERROR_KEYS)) {
        const list = errors.filter(e => e.reason === reason).map(e => e.text)
        if (list.length) out.push({ level: 'error', text: t('PlannerView.schedule.' + BREAK_ERROR_KEYS[reason], { list: list.join(', ') }) })
    }
    // Pause ganz außerhalb der Arbeitszeit: kein Fehler, zählt aber nicht
    const a = toMin(d.start)
    const b = toMin(d.end)
    if (a !== null && b !== null && b > a) {
        const outside = breaks.filter(([b0, b1]) => b1 <= a || b0 >= b)
        if (outside.length) {
            out.push({ level: 'warn', text: t('PlannerView.schedule.breaksOutside', { list: outside.map(([b0, b1]) => fmtTime(b0) + '–' + fmtTime(b1)).join(', ') }) })
        }
    }
    return out
}))
const hasError = computed(() => days.value.some(rowError))

function netOf(d, i) {
    if (d.mode === 'off') return 0
    if (d.mode === 'default') return fallback(i).net
    const a = toMin(d.start)
    const b = toMin(d.end)
    let net = b - a
    for (const [b0, b1] of parseBreaks(d.breaks)) net -= Math.max(0, Math.min(b, b1) - Math.max(a, b0))
    return Math.max(0, net)
}
const weekNet = computed(() => days.value.reduce((sum, d, i) => sum + (rowError(d) ? 0 : netOf(d, i)), 0))

function reset() {
    days.value = days.value.map((d, i) => {
        const base = fallback(i)
        return { mode: 'default', start: fmtTime(base.start), end: fmtTime(base.end), breaks: d.breaks }
    })
}

async function save() {
    if (!mechanicId.value || hasError.value) return
    const model = days.value.map(d => {
        if (d.mode === 'off') return { off: true }
        if (d.mode === 'own') return { start: d.start, end: d.end, breaks: (d.breaks || '').trim() }
        return null
    })
    // Sollstunden fürs Personalmodul: null = Firmenstandard, 0 = frei
    const hours = days.value.map((d, i) => {
        if (d.mode === 'default') return null
        return Math.round(netOf(d, i) / 60 * 100) / 100
    })
    saving.value = true
    try {
        await planner.saveSchedule(mechanicId.value, model.some(Boolean) ? { days: model } : null, hours, color.value)
        toasts.success(t('PlannerView.schedule.saved'))
        emit('saved')
        emit('update:modelValue', false)
    } catch (e) {
        if (e?.code === 'NO_PERMISSION') return   // meldet die Ansicht (Hinweis + Neuladen)
        toasts.error(t('PlannerView.error.save'), { text: e?.message || '' })
    } finally {
        saving.value = false
    }
}

watch(() => props.modelValue, (open) => {
    if (!open) return
    mechanicId.value = props.mechanic || planner.mechanics[0]?.id || null
    if (mechanicId.value) fill(mechanicId.value)
}, { immediate: true })

watch(mechanicId, (id) => { if (id) fill(id) })
</script>

<style scoped>
.psd__muted { font-size: 0.78rem; color: var(--oserp-text-muted); }
.psd__color { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); }
.psd__color-label { font-size: 0.88rem; margin-right: var(--oserp-gap-sm); }
.psd__swatch {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    width: 28px;
    height: 28px;
    padding: 0;
    border: 2px solid var(--oserp-surface);
    border-radius: 50%;
    cursor: pointer;
    position: relative;
}
.psd__swatch:hover { transform: scale(1.1); }
.psd__swatch--active { box-shadow: 0 0 0 2px var(--oserp-text, currentColor); }
/* schon vergeben: kleiner und blasser, aber weiter wählbar */
.psd__swatch--taken:not(.psd__swatch--active) { opacity: 0.4; transform: scale(0.82); }
.psd__swatch--custom { border: 1px dashed var(--oserp-border); background: var(--oserp-surface); overflow: hidden; }
.psd__swatch--custom input { position: absolute; inset: 0; opacity: 0; cursor: pointer; }
.psd__table { display: flex; flex-direction: column; gap: var(--oserp-gap-xs); overflow-x: auto; }
.psd__row {
    display: grid;
    grid-template-columns: 100px 190px 104px 104px minmax(140px, 1fr) 56px;
    align-items: center;
    gap: var(--oserp-gap-sm);
    min-width: 720px;
}
.psd__row--head { font-size: 0.72rem; color: var(--oserp-text-muted); }
.psd__row--sum {
    margin-top: var(--oserp-gap-xs);
    padding-top: var(--oserp-gap-sm);
    border-top: 1px solid var(--oserp-border);
    font-weight: 600;
}
.psd__weekday { font-size: 0.88rem; }
/* Hinweise zum Pausenfeld: unter dem Pausenfeld (Spalte 3 bis Ende), klein und ruhig */
.psd__notes { padding-left: calc(100px + 190px + 2 * var(--oserp-gap-sm)); min-width: 720px; margin-top: calc(-1 * var(--oserp-gap-xs) / 2); }
.psd__note { font-size: 0.74rem; line-height: 1.35; color: var(--oserp-text-muted); }
.psd__note--error { color: rgb(var(--v-theme-error)); }
.psd__note--warn { color: rgb(var(--v-theme-warning)); }
.psd__net { text-align: right; font-variant-numeric: tabular-nums; font-weight: 600; }
.psd__net--error { color: rgb(var(--v-theme-error)); }
</style>
