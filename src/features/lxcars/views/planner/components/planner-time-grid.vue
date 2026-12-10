<!-- src/features/lxcars/views/planner/components/planner-time-grid.vue -->
<!--
    Zeitraster des Werkstattplaners: die Zeit läuft senkrecht, jede Spalte ist
    ein Mechaniker an einem Tag. Tagesansicht = alle Mechaniker eines Tages,
    Wochenansicht eines Mechanikers = seine Tage nebeneinander.

    Jede Spalte zeigt Arbeitszeit (außerhalb grau), Pausen, Abwesenheiten und
    die Planungsblöcke in ihrer geplanten Dauer. Blöcke lassen sich ziehen
    (andere Uhrzeit, anderer Mechaniker, anderer Tag) und unten an der Kante in
    der Dauer ändern. Überschneidungen stehen nebeneinander und sind rot markiert.

    Jeder Block nennt Auftragsnummer, Kunde, Kennzeichen und Planzeit — auch der
    kürzeste (dann in einer Zeile). Blöcke abgeschlossener Aufträge, die noch in
    der Zukunft liegen, sind blass und belegen keine Zeit.
-->
<template>
    <div class="ptg" :style="{ '--ptg-cols': columns.length, '--ptg-height': height + 'px', '--ptg-hour': 60 * ppm + 'px' }">
        <div class="ptg__scroll" data-plan-scroll>
            <!-- Kopfzeile: je Spalte Name/Datum und Auslastung -->
            <div class="ptg__head" data-plan-sticky>
                <div class="ptg__corner" />
                <div
                    v-for="col in cols"
                    :key="'h' + col.key"
                    class="ptg__head-cell"
                    :class="{ 'ptg__head-cell--today': col.isToday, 'ptg__head-cell--off': col.info.sched.off }"
                    :style="{ '--mech-color': col.color }"
                >
                    <button type="button" class="ptg__head-title" :title="col.hint" @click="$emit('column-click', col)">
                        <span class="ptg__head-name">{{ col.title }}</span>
                        <span v-if="col.subtitle" class="ptg__head-sub">{{ col.subtitle }}</span>
                    </button>
                    <div v-if="col.info.sched.holiday" class="ptg__head-note">{{ col.info.sched.holiday }}</div>
                    <div v-else-if="col.info.sched.off" class="ptg__head-note">{{ t('PlannerView.dayOff') }}</div>
                    <div v-else-if="col.allDayAbsence" class="ptg__head-note ptg__head-note--absent">{{ col.allDayAbsence }}</div>
                    <planner-load :load="col.info" />
                </div>
            </div>

            <div class="ptg__body">
                <!-- Zeitachse -->
                <div class="ptg__axis">
                    <div v-for="h in hours" :key="h" class="ptg__hour" :style="{ top: (h * 60 - gridStart) * ppm + 'px' }">
                        {{ String(h).padStart(2, '0') }}:00
                    </div>
                </div>

                <!-- Spalten -->
                <div
                    v-for="col in cols"
                    :key="col.key"
                    class="ptg__col"
                    :class="{ 'ptg__col--today': col.isToday, 'ptg__col--target': isTarget(col) }"
                    data-plan-drop
                    data-grid="1"
                    :data-date="col.date"
                    :data-mechanic="col.mechanicId"
                    :data-grid-start="gridStart"
                    :data-grid-end="gridEnd"
                    :data-ppm="ppm"
                    @click="onColumnClick($event, col)"
                >
                    <!-- außerhalb der Arbeitszeit -->
                    <div
                        v-for="(band, i) in col.offBands"
                        :key="'o' + i"
                        class="ptg__off"
                        :style="bandStyle(band[0], band[1])"
                    />
                    <!-- Pausen -->
                    <div
                        v-for="(br, i) in col.breaks"
                        :key="'b' + i"
                        class="ptg__break"
                        :style="bandStyle(br[0], br[1])"
                    >
                        <span>{{ t('PlannerView.break') }}</span>
                    </div>
                    <!-- Abwesenheiten -->
                    <div
                        v-for="(a, i) in col.away"
                        :key="'a' + i"
                        class="ptg__absence"
                        :style="{ ...bandStyle(a.from, a.to), '--abs-color': a.color }"
                        :title="a.label"
                        @click.stop="$emit('absence-click', a.absence)"
                    >
                        <v-icon size="14" class="mr-1">{{ a.icon }}</v-icon>
                        <span>{{ a.label }}</span>
                    </div>

                    <!-- Jetzt-Linie -->
                    <div v-if="col.isToday && nowTop !== null" class="ptg__now" :style="{ top: nowTop + 'px' }" />

                    <!-- Vorschau beim Ziehen -->
                    <div v-if="isTarget(col) && preview" class="ptg__preview" :style="bandStyle(preview.from, preview.to)">
                        {{ fmtTime(preview.from) }}–{{ fmtTime(preview.to) }}
                    </div>

                    <!-- Planungsblöcke -->
                    <div
                        v-for="it in col.items"
                        :key="it.block.id"
                        class="ptg__block"
                        :class="{
                            'ptg__block--clash': it.clash || it.absent,
                            'ptg__block--outside': it.outside && !(it.clash || it.absent),
                            'ptg__block--done': it.done,
                            'ptg__block--stale': it.stale,
                            'ptg__block--small': it.height < 44,
                            'ptg__block--narrow': it.lanes > 1 && it.height >= 44,
                            'ptg__block--moving': isMoving(it.block),
                            'ptg__block--highlight': highlightOrder && it.block.oe_id === highlightOrder,
                        }"
                        :style="blockStyle(it)"
                        :title="blockTitle(it)"
                        @pointerdown="onBlockPointerDown($event, it, col)"
                        @click.stop="onBlockClick(it.block)"
                    >
                        <div class="ptg__block-top">
                            <span class="ptg__block-time">{{ fmtTime(it.from) }}–{{ fmtTime(it.shownTo) }}</span>
                            <v-icon v-if="it.clash || it.absent" size="14" color="error" class="ptg__block-icon ml-1">mdi-alert</v-icon>
                            <v-icon v-else-if="it.outside" size="14" color="warning" class="ptg__block-icon ml-1">mdi-clock-alert-outline</v-icon>
                            <v-icon v-else-if="it.stale" size="14" class="ptg__block-icon ml-1">mdi-check-circle-outline</v-icon>
                            <v-spacer />
                            <span class="ptg__block-plan">{{ fmtDuration(it.shownMinutes) }} {{ t('PlannerView.unit.hoursShort') }}</span>
                        </div>
                        <div class="ptg__block-main">
                            <span v-if="it.statusColor" class="ptg__status" :style="{ background: it.statusColor }" :title="it.block.status" />
                            <strong>{{ it.block.ordnumber }}</strong>
                            <span v-if="it.block.customer_name"> · {{ it.block.customer_name }}</span>
                            <!-- ohne eigene Fahrzeugzeile steht das Kennzeichen hier -->
                            <span v-if="it.height < SUB_MIN && it.block.kennzeichen"> · {{ it.block.kennzeichen }}</span>
                        </div>
                        <div v-if="it.height >= SUB_MIN" class="ptg__block-sub">
                            {{ [it.block.kennzeichen, it.block.vehicle].filter(Boolean).join(' · ') }}
                        </div>
                        <div v-if="it.height >= 84 && it.block.description" class="ptg__block-sub ptg__block-desc">
                            {{ it.block.description }}
                        </div>
                        <!-- Dauer ändern: nur dort, wo der Block endet (bei Blöcken über Mitternacht am Folgetag) -->
                        <div v-if="it.isEnd && planner.can_plan" class="ptg__resize" @pointerdown.stop.prevent="onResizeStart($event, it, col)" @click.stop />
                    </div>
                </div>
            </div>
        </div>
    </div>
</template>

<script setup>
import { computed, ref, onMounted, onUnmounted } from 'vue'
import { useI18n } from 'vue-i18n'
import PlannerLoad from './planner-load.vue'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'
import { dragState, beginPlannerDrag, wasJustDragged } from '@/features/lxcars/composables/usePlannerDrag.js'
import { fmtTime, fmtDuration, blockEnd, snap, planMinutes, splitTs, SNAP_MINUTES } from '@/features/lxcars/utils/plannerTime.js'

const props = defineProps({
    // [{ key, date, mechanicId, title, subtitle, hint, isToday }]
    columns: { type: Array, required: true },
    gridStart: { type: Number, default: 420 },
    gridEnd: { type: Number, default: 1080 },
    ppm: { type: Number, default: 1 },                  // Pixel je Minute
    statusColors: { type: Object, default: () => ({}) },
    highlightOrder: { type: Number, default: null },
    onDrop: { type: Function, default: null },          // (payload, target) nach dem Ablegen
})

const emit = defineEmits(['block-click', 'slot-click', 'block-resize', 'absence-click', 'column-click'])

const { t } = useI18n()
const planner = plannerStore()

// ab dieser Blockhöhe (Pixel) hat das Fahrzeug eine eigene Zeile — eine Stunde reicht dafür
const SUB_MIN = 52

const height = computed(() => (props.gridEnd - props.gridStart) * props.ppm)
const hours = computed(() => {
    const out = []
    for (let h = Math.ceil(props.gridStart / 60); h * 60 < props.gridEnd; h++) out.push(h)
    return out
})

function clip(min) {
    return Math.max(props.gridStart, Math.min(props.gridEnd, min))
}

function bandStyle(from, to) {
    const a = clip(from)
    const b = clip(to)
    return { top: (a - props.gridStart) * props.ppm + 'px', height: Math.max(0, b - a) * props.ppm + 'px' }
}

// ── Dauer ändern (untere Kante ziehen) ─────────────────────────────────────
const resizing = ref(null)   // { blockId, from, to, startY, origTo }

function onResizeStart(event, it, col) {
    // läuft schon ein Zug (Ziehen oder Dauer ändern), gehört ein weiterer Finger nicht dazu
    if (!planner.can_plan || resizing.value || dragState.active) return
    resizing.value = { blockId: it.block.id, block: it.block, date: col.date, from: it.from, to: it.to, origTo: it.to, startY: event.clientY, pointerId: event.pointerId }
    window.addEventListener('pointermove', onResizeMove)
    window.addEventListener('pointerup', onResizeEnd)
    window.addEventListener('pointercancel', onResizeCancel)
    window.addEventListener('keydown', onResizeKey)
}
function onResizeKey(event) {
    if (event.key !== 'Escape') return
    // die Maustaste ist noch gedrückt: der Klick beim Loslassen darf nichts öffnen
    resizedAt = Date.now() + 60000
    const release = () => {
        window.removeEventListener('pointerup', release, true)
        resizedAt = Date.now()
    }
    window.addEventListener('pointerup', release, true)
    onResizeCancel()
}
/** Ein zweiter Finger oder die aufliegende Hand gehört nicht zu diesem Zug */
function otherPointer(event) {
    const r = resizing.value
    return !!r && event?.pointerId !== undefined && r.pointerId !== undefined && event.pointerId !== r.pointerId
}
function onResizeMove(event) {
    const r = resizing.value
    if (!r || otherPointer(event)) return
    const moved = (event.clientY - r.startY) / props.ppm
    // ohne echte Bewegung bleibt das Ende, wie es ist — sonst würde schon ein Klick
    // auf die Kante eine Planzeit wie 2:03 auf das Raster runden
    if (Math.abs(moved) < SNAP_MINUTES / 2) { r.to = r.origTo; return }
    r.to = Math.max(r.from + SNAP_MINUTES, Math.min(1440, snap(r.origTo + moved)))
}
function stopResize() {
    window.removeEventListener('pointermove', onResizeMove)
    window.removeEventListener('pointerup', onResizeEnd)
    window.removeEventListener('pointercancel', onResizeCancel)
    window.removeEventListener('keydown', onResizeKey)
}
// Nach dem Loslassen feuert der Browser noch einen click auf den Block —
// der darf den Dialog nicht (mit dem Stand vor dem Speichern) öffnen.
let resizedAt = 0
function onResizeEnd(event) {
    if (otherPointer(event)) return
    const r = resizing.value
    stopResize()
    resizing.value = null
    resizedAt = Date.now()
    if (r && r.to !== r.origTo) emit('block-resize', { block: r.block, date: r.date, endMinute: r.to })
}
function onResizeCancel(event) {
    if (otherPointer(event)) return
    stopResize()
    resizing.value = null
}

// ── Spalten aufbereiten ────────────────────────────────────────────────────
const cols = computed(() => props.columns.map(col => {
    const info = planner.day(col.mechanicId, col.date)
    const sched = info.sched
    const offBands = sched.off
        ? [[props.gridStart, props.gridEnd]]
        : [[props.gridStart, sched.start], [sched.end, props.gridEnd]].filter(b => b[1] > b[0])
    const away = info.away.map(a => {
        const cat = a.absence.category_id ? planner.categoryOf(a.absence.category_id) : null
        const vacation = a.absence.source === 'vacation'
        return {
            ...a,
            label: vacation ? t('PlannerView.absence.vacation') : (cat?.label || a.absence.title || t('PlannerView.absence.title')),
            color: vacation ? 'rgb(var(--v-theme-success))' : ((cat?.color || '').trim() || 'rgb(var(--v-theme-error))'),
            icon: vacation ? 'mdi-beach' : 'mdi-account-off-outline',
        }
    })
    const allDay = away.find(a => !sched.off && a.from <= sched.start && a.to >= sched.end)
    const items = info.items.map(it => {
        const r = resizing.value && resizing.value.blockId === it.block.id ? resizing.value : null
        const to = r ? r.to : it.to
        const top = (clip(it.from) - props.gridStart) * props.ppm
        const h = Math.max(18, (clip(to) - clip(it.from)) * props.ppm)
        // beim Ziehen der Dauer läuft die Planzeit mit (gleiche Rechnung wie beim Speichern)
        let shownMinutes = Number(it.block.minutes) || 0
        if (r) {
            shownMinutes = splitTs(it.block.dtstart).date === col.date
                ? Math.max(5, planMinutes(it.from, r.to, sched.off ? [] : sched.breaks))
                : Math.max(5, shownMinutes + (r.to - r.origTo))
        }
        return {
            ...it,
            shownTo: to,
            shownMinutes,
            top,
            height: h,
            done: it.block.instructions_total > 0 && it.block.instructions_done >= it.block.instructions_total,
            // die Fläche trägt die Farbe des Mechanikers, der Auftragsstatus steht als Punkt davor
            color: planner.colorOf(it.block.mechanic_id),
            statusColor: props.statusColors[it.block.status] || null,
        }
    })
    return { ...col, color: planner.colorOf(col.mechanicId), info, offBands, breaks: sched.off ? [] : sched.breaks, away, items, allDayAbsence: allDay?.label || '' }
}))

function blockStyle(it) {
    const width = 100 / it.lanes
    return {
        top: it.top + 'px',
        height: it.height + 'px',
        left: `calc(${it.lane * width}% + 2px)`,
        width: `calc(${width}% - 4px)`,
        '--block-accent': it.color || 'var(--oserp-primary)',
    }
}

function blockTitle(it) {
    const b = it.block
    const lines = [
        `${b.ordnumber} · ${b.customer_name || ''}`,
        [b.kennzeichen, b.vehicle].filter(Boolean).join(' · '),
        `${fmtTime(it.from)}–${fmtTime(it.to)} · ${t('PlannerView.planTime')} ${fmtDuration(b.minutes)} ${t('PlannerView.unit.hours')}`,
        b.description || '',
        [planner.employeeName(b.mechanic_id), b.status].filter(Boolean).join(' · '),
    ]
    if (it.stale) lines.push(t('PlannerView.block.staleHint'))
    if (it.clash) lines.push('⚠ ' + t('PlannerView.conflict.overlap'))
    if (it.absent) lines.push('⚠ ' + t('PlannerView.conflict.absent'))
    if (it.outside && !it.clash && !it.absent) lines.push(t('PlannerView.conflict.outside'))
    return lines.filter(Boolean).join('\n')
}

// ── Ziehen ─────────────────────────────────────────────────────────────────
function onBlockPointerDown(event, it, col) {
    if (!props.onDrop) return
    const rect = event.currentTarget.getBoundingClientRect()
    const grab = (event.clientY - rect.top) / props.ppm
    beginPlannerDrag(event, {
        type: 'block',
        block: it.block,
        minutes: it.block.minutes,
        label: it.block.ordnumber,
        sub: it.block.customer_name || '',
        fromDate: col.date,
    }, props.onDrop, grab)
}

function onBlockClick(block) {
    if (wasJustDragged() || Date.now() - resizedAt < 400) return
    emit('block-click', block)
}

function isMoving(block) {
    return dragState.active && dragState.payload?.type === 'block' && dragState.payload.block.id === block.id
}

function isTarget(col) {
    const tg = dragState.target
    return dragState.active && !!tg && tg.minute !== null && tg.date === col.date && tg.mechanicId === col.mechanicId
}

/** Vorschau am Ziel: Beginn im Raster, Ende mit den Pausen des Zielmechanikers */
const preview = computed(() => {
    const tg = dragState.target
    if (!dragState.active || !tg || tg.minute === null) return null
    const sched = planner.scheduleOf(tg.mechanicId, tg.date)
    const minutes = dragState.payload?.minutes || 60
    return { from: tg.minute, to: blockEnd(tg.minute, minutes, sched.off ? [] : sched.breaks) }
})

function onColumnClick(event, col) {
    if (!planner.can_plan) return
    if (wasJustDragged() || resizing.value || Date.now() - resizedAt < 400) return
    const rect = event.currentTarget.getBoundingClientRect()
    const raw = props.gridStart + (event.clientY - rect.top) / props.ppm
    const minute = Math.max(props.gridStart, Math.floor(raw / SNAP_MINUTES) * SNAP_MINUTES)
    emit('slot-click', { date: col.date, mechanicId: col.mechanicId, minute })
}

// ── Jetzt-Linie ────────────────────────────────────────────────────────────
const nowMin = ref(null)
let nowTimer = null
function tick() {
    const d = new Date()
    nowMin.value = d.getHours() * 60 + d.getMinutes()
}
const nowTop = computed(() => {
    if (nowMin.value === null || nowMin.value < props.gridStart || nowMin.value > props.gridEnd) return null
    return (nowMin.value - props.gridStart) * props.ppm
})
onMounted(() => { tick(); nowTimer = setInterval(tick, 60000) })
onUnmounted(() => { clearInterval(nowTimer); stopResize() })

</script>

<style scoped>
.ptg {
    --ptg-axis: 52px;
    --ptg-col-min: 150px;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    background: var(--oserp-surface);
    overflow: hidden;
}
.ptg__scroll {
    overflow: auto;
    max-height: calc(100vh - 230px);
    max-height: calc(100dvh - 230px);   /* Tablet: Höhe ohne die Browserleisten */
    min-height: 320px;
}
.ptg__head,
.ptg__body {
    display: grid;
    grid-template-columns: var(--ptg-axis) repeat(var(--ptg-cols), minmax(var(--ptg-col-min), 1fr));
    min-width: calc(var(--ptg-axis) + var(--ptg-cols) * var(--ptg-col-min));
}
.ptg__head {
    position: sticky;
    top: 0;
    z-index: 6;
    background: var(--oserp-section-head-bg);
    border-bottom: 1px solid var(--oserp-border);
}
.ptg__corner {
    position: sticky;
    left: 0;
    z-index: 7;
    background: var(--oserp-section-head-bg);
}
.ptg__head-cell {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-sm);
    border-left: 1px solid var(--oserp-border-soft);
    min-width: 0;
}
.ptg__head-cell--today { background: var(--oserp-primary-soft); }
/* Farbe des Mechanikers als Leiste über seiner Spalte */
.ptg__head-cell { box-shadow: inset 0 4px 0 var(--mech-color, transparent); padding-top: calc(var(--oserp-gap-sm) + 4px); }
/* Auftragsstatus als Punkt vor der Auftragsnummer */
.ptg__status {
    display: inline-block;
    width: 8px;
    height: 8px;
    margin-right: 4px;
    border-radius: 50%;
    box-shadow: 0 0 0 1px var(--oserp-surface);
    vertical-align: baseline;
}
.ptg__head-title {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    text-align: left;
    background: none;
    border: 0;
    padding: 0;
    color: inherit;
    cursor: pointer;
    min-width: 0;
}
@media (hover: hover) { .ptg__head-title:hover .ptg__head-name { color: var(--oserp-primary); } }
.ptg__head-name {
    font-weight: 600;
    font-size: 0.9rem;
    line-height: 1.2;
    max-width: 100%;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}
.ptg__head-sub {
    font-size: 0.75rem;
    color: var(--oserp-text-muted);
}
.ptg__head-note {
    font-size: 0.72rem;
    color: var(--oserp-text-muted);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}
.ptg__head-note--absent { color: rgb(var(--v-theme-error)); font-weight: 600; }

.ptg__axis {
    position: sticky;
    left: 0;
    z-index: 5;
    height: var(--ptg-height);
    background: var(--oserp-surface);
    border-right: 1px solid var(--oserp-border-soft);
}
.ptg__hour {
    position: absolute;
    right: var(--oserp-gap-xs);
    transform: translateY(-50%);
    font-size: 0.72rem;
    color: var(--oserp-text-muted);
    font-variant-numeric: tabular-nums;
}
.ptg__hour:first-child { transform: none; }

.ptg__col {
    position: relative;
    height: var(--ptg-height);
    border-left: 1px solid var(--oserp-border-soft);
    /* Stundenlinien kräftig, halbe Stunden zart; das Raster beginnt immer zur vollen Stunde */
    background-image:
        linear-gradient(to bottom, var(--oserp-border) 1px, transparent 1px),
        linear-gradient(to bottom, var(--oserp-border-soft) 1px, transparent 1px);
    background-size: 100% var(--ptg-hour), 100% calc(var(--ptg-hour) / 2);
    cursor: cell;
}
.ptg__col--today { background-color: var(--oserp-primary-faint); }
.ptg__col--target { box-shadow: inset 0 0 0 2px var(--oserp-primary); }

.ptg__off,
.ptg__break,
.ptg__absence,
.ptg__preview,
.ptg__now,
.ptg__block {
    position: absolute;
    left: 0;
    right: 0;
}
.ptg__off {
    background: color-mix(in srgb, var(--oserp-text-muted) 14%, transparent);
    pointer-events: none;
}
.ptg__break {
    display: flex;
    align-items: center;
    /* rechts: neben einem halb breiten Block (Überschneidung) bleibt das Wort lesbar */
    justify-content: flex-end;
    padding-right: 8px;
    font-size: 0.7rem;
    color: var(--oserp-text-muted);
    background: repeating-linear-gradient(135deg,
        color-mix(in srgb, var(--oserp-text-muted) 16%, transparent) 0 6px,
        transparent 6px 12px);
    pointer-events: none;
    overflow: hidden;
}
.ptg__absence {
    z-index: 1;
    display: flex;
    align-items: flex-start;
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    font-size: 0.75rem;
    font-weight: 600;
    color: var(--abs-color);
    background: repeating-linear-gradient(135deg,
        color-mix(in srgb, var(--abs-color) 22%, transparent) 0 8px,
        color-mix(in srgb, var(--abs-color) 9%, transparent) 8px 16px);
    border-left: 3px solid var(--abs-color);
    cursor: pointer;
    overflow: hidden;
}
.ptg__now {
    z-index: 4;
    height: 0;
    border-top: 2px solid rgb(var(--v-theme-error));
    pointer-events: none;
}
.ptg__preview {
    z-index: 5;
    left: 2px;
    right: 2px;
    border: 2px dashed var(--oserp-primary);
    border-radius: var(--oserp-radius-sm);
    background: color-mix(in srgb, var(--oserp-primary) 14%, transparent);
    font-size: 0.72rem;
    font-weight: 600;
    color: var(--oserp-primary);
    padding: 2px var(--oserp-gap-xs);
    pointer-events: none;
}

.ptg__block {
    z-index: 3;
    right: auto;
    display: flex;
    flex-direction: column;
    gap: 1px;
    padding: 3px var(--oserp-gap-xs) 3px var(--oserp-gap-sm);
    border-radius: var(--oserp-radius-sm);
    border: 1px solid color-mix(in srgb, var(--block-accent) 45%, transparent);
    border-left: 4px solid var(--block-accent);
    background: color-mix(in srgb, var(--block-accent) 16%, var(--oserp-surface));
    font-size: 0.78rem;
    line-height: 1.25;
    overflow: hidden;
    cursor: grab;
    /* mit dem Finger: wischen scrollt das Raster, kurz halten und dann ziehen verschiebt den Block */
    touch-action: pan-x pan-y;
    user-select: none;
    -webkit-user-select: none;
    -webkit-touch-callout: none;
    box-shadow: 0 1px 2px rgba(0, 0, 0, 0.12);
}
@media (hover: hover) { .ptg__block:hover { box-shadow: 0 2px 6px rgba(0, 0, 0, 0.22); z-index: 4; } }
.ptg__block--moving { opacity: 0.35; }
.ptg__block--done { opacity: 0.72; }
.ptg__block--stale { opacity: 0.45; border-style: dashed; border-left-style: solid; }
.ptg__block--stale .ptg__block-main { text-decoration: line-through; }
.ptg__block--clash {
    border-color: rgb(var(--v-theme-error));
    border-left-color: rgb(var(--v-theme-error));
    box-shadow: 0 0 0 1px rgb(var(--v-theme-error));
    background: repeating-linear-gradient(135deg,
        color-mix(in srgb, rgb(var(--v-theme-error)) 16%, var(--oserp-surface)) 0 8px,
        color-mix(in srgb, var(--block-accent) 14%, var(--oserp-surface)) 8px 16px);
}
.ptg__block--outside { border-style: dashed; border-left-style: solid; }
.ptg__block--highlight { box-shadow: 0 0 0 3px var(--oserp-primary); }
.ptg__block-top {
    display: flex;
    align-items: center;
    font-size: 0.7rem;
    color: var(--oserp-text-muted);
    font-variant-numeric: tabular-nums;
    white-space: nowrap;
}
.ptg__block-plan { font-weight: 600; }
.ptg__block-main,
.ptg__block-sub {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}
.ptg__block-sub { color: var(--oserp-text-muted); font-size: 0.72rem; }
.ptg__block-desc { font-style: italic; }
/* Kurze Blöcke: alles in einer Zeile — Uhrzeit, Auftrag · Kunde · Kennzeichen, rechts die Planzeit */
.ptg__block--small { flex-direction: row; align-items: center; gap: var(--oserp-gap-sm); padding-top: 0; padding-bottom: 0; }
.ptg__block--small .ptg__block-top { display: contents; }
.ptg__block--small .ptg__block-time { order: 1; flex: 0 0 auto; font-size: 0.7rem; color: var(--oserp-text-muted); font-variant-numeric: tabular-nums; }
.ptg__block--small .ptg__block-icon { order: 2; flex: 0 0 auto; margin: 0 !important; }
.ptg__block--small .ptg__block-main { order: 3; flex: 1 1 auto; min-width: 0; }
.ptg__block--small .ptg__block-plan { order: 4; flex: 0 0 auto; font-size: 0.7rem; color: var(--oserp-text-muted); font-variant-numeric: tabular-nums; }
.ptg__block--small .v-spacer { display: none; }
/* Schmale Blöcke (nebeneinander bei Überschneidung): Kopfzeile bricht um, Auftrag und Kunde auf zwei Zeilen */
.ptg__block--narrow .ptg__block-top { flex-wrap: wrap; }
.ptg__block--narrow .ptg__block-top .v-spacer { display: none; }
.ptg__block--narrow .ptg__block-plan { flex-basis: 100%; }
.ptg__block--narrow .ptg__block-main {
    white-space: normal;
    display: -webkit-box;
    -webkit-box-orient: vertical;
    -webkit-line-clamp: 2;
    line-clamp: 2;
}
.ptg__resize {
    position: absolute;
    left: 0;
    right: 0;
    bottom: 0;
    height: 7px;
    cursor: ns-resize;
    touch-action: none;
}
@media (hover: hover) { .ptg__resize:hover { background: color-mix(in srgb, var(--block-accent) 40%, transparent); } }
/* Finger und Stift brauchen eine größere Griffkante */
@media (pointer: coarse) {
    .ptg__resize { height: 18px; }
}
</style>
