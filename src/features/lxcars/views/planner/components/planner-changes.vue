<!-- src/features/lxcars/views/planner/components/planner-changes.vue -->
<!--
    Änderungsprotokoll eines Mechanikers im Werkstattplaner: wer hat wann eine
    Abwesenheit eingetragen, geändert oder gelöscht (kind „absence") bzw. das
    Arbeitszeitmodell geändert (kind „schedule"). Steht in den Dialogen für
    Abwesenheiten und Arbeitszeiten.

    Protokolliert wird, was im Planer eingetragen wird — Urlaub aus dem
    Personalmodul, Termine aus dem normalen Kalender und die Farbe nicht.
    Ohne Einträge zeigt der Baustein nichts.
-->
<template>
    <div v-if="loading || rows.length || !available" class="pch">
        <div class="pch__title">
            {{ title }}
            <v-progress-circular v-if="loading" indeterminate size="14" width="2" class="ml-2" />
        </div>
        <div v-if="!loading && !available" class="pch__muted">{{ t('PlannerView.history.unavailable') }}</div>
        <div v-for="h in shown" :key="h.id" class="pch__entry">
            <div class="pch__head">
                <v-icon size="14" class="mr-1">{{ h.icon }}</v-icon>
                <strong>{{ h.title }}</strong>
                <span v-if="h.label" class="pch__muted ml-2">{{ h.label }}</span>
                <v-spacer />
                <span class="pch__muted">{{ h.when }} · {{ h.who }}</span>
            </div>
            <div v-for="(line, i) in h.lines" :key="i" class="pch__line">{{ line }}</div>
        </div>
        <a v-if="rows.length > shown.length" href="#" class="pch__more" @click.prevent="showAll = true">
            {{ t('PlannerView.month.more', { n: rows.length - shown.length }) }}
        </a>
    </div>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'
import { fmtTime, splitTs, fromIso, addDays, weekStart, isoDate } from '@/features/lxcars/utils/plannerTime.js'

const props = defineProps({
    kind: { type: String, required: true },          // 'absence' | 'schedule'
    mechanicId: { type: Number, default: null },
    absenceId: { type: Number, default: null },      // nur diese Abwesenheit (sonst alle des Mechanikers)
    active: { type: Boolean, default: false },       // der Dialog ist offen
    limit: { type: Number, default: 8 },
})

const { t, locale } = useI18n()
const planner = plannerStore()

const rows = ref([])
const available = ref(true)
const loading = ref(false)
const showAll = ref(false)

const shown = computed(() => (showAll.value ? rows.value : rows.value.slice(0, props.limit)))

const title = computed(() => {
    if (props.kind === 'absence' && !props.absenceId && props.mechanicId) {
        return t('PlannerView.history.absencesOf', { name: planner.employeeName(props.mechanicId) })
    }
    return t('PlannerView.history.title')
})

// ── Anzeige ────────────────────────────────────────────────────────────────
function fmtDay(ts) {
    return fromIso(splitTs(ts).date).toLocaleDateString(locale.value, { weekday: 'short', day: '2-digit', month: '2-digit', year: 'numeric' })
}
/** Zeitpunkt einer Abwesenheit: ganztägig nur der Tag, sonst mit Uhrzeit */
function point(ts, allDay) {
    if (!ts) return '–'
    return allDay ? fmtDay(ts) : fmtDay(ts) + ' ' + fmtTime(splitTs(ts).min)
}
/** Zeitraum: ganztägig stehen erster und letzter Tag im Protokoll */
function period(start, end, allDay) {
    if (!start) return ''
    const a = splitTs(start)
    const b = end ? splitTs(end) : a
    if (allDay) return a.date === b.date ? fmtDay(start) : fmtDay(start) + ' – ' + fmtDay(end)
    return fmtDay(start) + ' ' + fmtTime(a.min) + ' – ' + (a.date === b.date ? '' : fmtDay(end) + ' ') + fmtTime(b.min)
}
function arrow(label, before, after) {
    return label + ': ' + (before || '–') + ' → ' + (after || '–')
}

function describeAbsence(row, base) {
    const c = row.changes || {}
    const allDay = !!c.is_all_day
    if (row.action === 'INSERT') {
        return { ...base, icon: 'mdi-account-off-outline', title: t('PlannerView.history.absenceAdded'),
            lines: [[c.kind?.new, period(c.dtstart?.new, c.dtend?.new, allDay), c.note?.new].filter(Boolean).join(' · ')] }
    }
    if (row.action === 'DELETE') {
        return { ...base, icon: 'mdi-delete-outline', title: t('PlannerView.history.absenceDeleted'),
            lines: [[c.kind?.old, period(c.dtstart?.old, c.dtend?.old, allDay), c.note?.old].filter(Boolean).join(' · ')] }
    }
    // vor der Änderung galt die alte Einstellung „ganztägig"
    const wasAllDay = c.all_day ? !!c.all_day.old : allDay
    const lines = []
    if (c.dtstart) lines.push(arrow(t('PlannerView.absence.from'), point(c.dtstart.old, wasAllDay), point(c.dtstart.new, allDay)))
    if (c.dtend) lines.push(arrow(t('PlannerView.absence.to'), point(c.dtend.old, wasAllDay), point(c.dtend.new, allDay)))
    if (c.kind) lines.push(arrow(t('PlannerView.absence.kind'), c.kind.old, c.kind.new))
    if (c.mechanic_id) lines.push(arrow(t('PlannerView.mechanic'), planner.employeeName(c.mechanic_id.old), planner.employeeName(c.mechanic_id.new)))
    if (c.note) lines.push(arrow(t('PlannerView.absence.note'), c.note.old, c.note.new))
    return { ...base, icon: 'mdi-pencil-outline', title: t('PlannerView.history.changed'),
        // in der Liste aller Abwesenheiten: welche gemeint ist
        label: props.absenceId ? '' : (row.row_label || ''), lines }
}

// Eine beliebige Woche als Muster für die Namen Mo–So
const sampleMonday = weekStart(isoDate(new Date()))
const weekdayNames = computed(() => Array.from({ length: 7 }, (_, i) =>
    fromIso(addDays(sampleMonday, i)).toLocaleDateString(locale.value, { weekday: 'long' })))

function modelDays(text) {
    if (!text) return []
    try { return JSON.parse(text)?.days || [] } catch (e) { return [] }
}
function dayText(d) {
    if (!d) return t('PlannerView.schedule.modeDefault')
    if (d.off) return t('PlannerView.schedule.modeOff')
    return d.start + '–' + d.end + (d.breaks ? ', ' + t('PlannerView.schedule.breaks') + ' ' + d.breaks : '')
}
function describeSchedule(row, base) {
    const before = modelDays(row.changes?.schedule?.old)
    const after = modelDays(row.changes?.schedule?.new)
    const lines = []
    for (let i = 0; i < 7; i++) {
        const a = dayText(before[i])
        const b = dayText(after[i])
        if (a !== b) lines.push(weekdayNames.value[i] + ': ' + a + ' → ' + b)
    }
    return { ...base, icon: 'mdi-account-clock-outline', title: t('PlannerView.history.scheduleChanged'), lines }
}

function describe(row) {
    const base = {
        id: row.id,
        when: new Date(String(row.itime).replace(' ', 'T')).toLocaleString(locale.value, { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }),
        who: row.actor_name || t('PlannerView.history.system'),
        label: '',
    }
    return props.kind === 'schedule' ? describeSchedule(row, base) : describeAbsence(row, base)
}

// ── Laden ──────────────────────────────────────────────────────────────────
let token = 0
async function load() {
    const mine = ++token
    showAll.value = false
    rows.value = []
    if (!props.active || !planner.can_plan || (!props.mechanicId && !props.absenceId)) { loading.value = false; return }
    loading.value = true
    try {
        const res = await planner.loadChanges(props.kind, props.mechanicId, props.absenceId)
        if (mine !== token) return
        available.value = res.available
        rows.value = res.history.map(describe)
    } catch (e) {
        // das Protokoll ist Beiwerk: ohne es bleibt der Dialog benutzbar
        if (mine === token) rows.value = []
    } finally {
        if (mine === token) loading.value = false
    }
}
watch(() => [props.active, props.kind, props.mechanicId, props.absenceId], load, { immediate: true })
</script>

<style scoped>
.pch { margin-top: var(--oserp-gap-lg); }
.pch__title {
    display: flex;
    align-items: center;
    margin-bottom: var(--oserp-gap-sm);
    font-size: var(--oserp-section-title-size);
    font-weight: var(--oserp-section-title-weight);
}
.pch__muted { font-size: 0.78rem; color: var(--oserp-text-muted); }
.pch__entry {
    padding: var(--oserp-gap-xs) 0;
    border-top: 1px solid var(--oserp-border-soft);
    font-size: 0.8rem;
}
.pch__head { display: flex; align-items: center; flex-wrap: wrap; }
.pch__line { padding-left: 18px; color: var(--oserp-text-muted); font-variant-numeric: tabular-nums; }
.pch__more { display: inline-block; margin-top: var(--oserp-gap-xs); font-size: 0.78rem; }
</style>
