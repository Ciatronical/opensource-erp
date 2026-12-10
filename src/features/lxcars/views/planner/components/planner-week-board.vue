<!-- src/features/lxcars/views/planner/components/planner-week-board.vue -->
<!--
    Wochenübersicht des Werkstattplaners: eine Zeile je Mechaniker, eine Spalte
    je Tag. Jede Zelle zeigt die Auslastung des Tages und die Blöcke in der
    Reihenfolge ihrer Uhrzeit. Blöcke lassen sich in eine andere Zelle ziehen
    (anderer Tag oder anderer Mechaniker, die Uhrzeit bleibt), Aufträge aus der
    offenen Planungsliste landen auf dem ersten freien Platz des Tages.
-->
<template>
    <div class="pwb" :style="{ '--pwb-cols': dates.length }">
        <div class="pwb__scroll" data-plan-scroll>
            <div class="pwb__grid">
                <!-- Kopfzeile: Tage mit Gesamtauslastung der Werkstatt -->
                <div class="pwb__corner">{{ t('PlannerView.mechanic') }}</div>
                <div
                    v-for="d in dayHeads"
                    :key="'h' + d.date"
                    class="pwb__head"
                    :class="{ 'pwb__head--today': d.isToday }"
                >
                    <button type="button" class="pwb__head-title" :title="t('PlannerView.openDay')" @click="$emit('day-click', d.date)">
                        <span class="pwb__head-name">{{ d.weekday }}</span>
                        <span class="pwb__head-sub">{{ d.label }}</span>
                    </button>
                    <div v-if="d.holiday" class="pwb__note">{{ d.holiday }}</div>
                    <planner-load :load="d.total" />
                </div>

                <!-- eine Zeile je Mechaniker -->
                <template v-for="row in rows" :key="row.id">
                    <div class="pwb__name" :style="{ '--mech-color': row.color }">
                        <button type="button" class="pwb__name-btn" :title="t('PlannerView.openMechanicWeek')" @click="$emit('mechanic-click', row.id)">
                            <span class="pwb__dot" :style="{ background: row.color }" />{{ row.name }}
                        </button>
                        <planner-load :load="row.total" />
                    </div>
                    <div
                        v-for="cell in row.cells"
                        :key="row.id + '|' + cell.date"
                        class="pwb__cell"
                        :class="{
                            'pwb__cell--off': cell.info.sched.off,
                            'pwb__cell--today': cell.isToday,
                            'pwb__cell--target': isTarget(row.id, cell.date),
                        }"
                        data-plan-drop
                        :data-date="cell.date"
                        :data-mechanic="row.id"
                        @click="onCellClick(row.id, cell.date)"
                    >
                        <div class="pwb__cell-head">
                            <span v-if="cell.info.sched.off" class="pwb__note">{{ cell.info.sched.holiday || t('PlannerView.dayOff') }}</span>
                            <span v-else class="pwb__hours">{{ fmtTime(cell.info.sched.start) }}–{{ fmtTime(cell.info.sched.end) }}</span>
                            <v-spacer />
                            <span v-if="cell.info.pct !== null" class="pwb__pct" :class="'pwb__pct--' + cell.info.level">{{ cell.info.pct }} %</span>
                            <v-icon v-if="cell.info.over > 0" size="14" color="error" :title="overHint(cell.info, t)">mdi-alert-outline</v-icon>
                        </div>
                        <div
                            v-for="(a, i) in cell.away"
                            :key="'a' + i"
                            class="pwb__absence"
                            :style="{ '--abs-color': a.color }"
                            @click.stop="$emit('absence-click', a.absence)"
                        >
                            <v-icon size="14" class="mr-1">{{ a.icon }}</v-icon>
                            <span class="pwb__absence-label">{{ a.label }}</span>
                            <span v-if="!a.allDay" class="pwb__absence-time">{{ fmtTime(a.from) }}–{{ fmtTime(a.to) }}</span>
                        </div>
                        <div
                            v-for="it in cell.info.items"
                            :key="it.block.id"
                            class="pwb__chip"
                            :class="{
                                'pwb__chip--clash': it.clash || it.absent,
                                'pwb__chip--stale': it.stale,
                                'pwb__chip--moving': isMoving(it.block),
                                'pwb__chip--highlight': highlightOrder && it.block.oe_id === highlightOrder,
                            }"
                            :style="{ '--block-accent': row.color || 'var(--oserp-primary)' }"
                            :title="chipTitle(it)"
                            @pointerdown="onChipPointerDown($event, it, cell.date)"
                            @click.stop="onChipClick(it.block)"
                        >
                            <span class="pwb__chip-time">{{ fmtTime(it.from) }}</span>
                            <span class="pwb__chip-text">
                                <span v-if="statusColors[it.block.status]" class="pwb__status" :style="{ background: statusColors[it.block.status] }" :title="it.block.status" />
                                <strong>{{ it.block.ordnumber }}</strong>
                                <template v-if="it.block.kennzeichen"> · {{ it.block.kennzeichen }}</template>
                                <template v-if="it.block.customer_name"> · {{ it.block.customer_name }}</template>
                            </span>
                            <v-icon v-if="it.clash || it.absent" size="14" color="error">mdi-alert</v-icon>
                            <span class="pwb__chip-plan">{{ fmtDuration(it.block.minutes) }}</span>
                        </div>
                    </div>
                </template>
            </div>
        </div>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import PlannerLoad from './planner-load.vue'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'
import { dragState, beginPlannerDrag, wasJustDragged } from '@/features/lxcars/composables/usePlannerDrag.js'
import { fmtTime, fmtDuration, fromIso, isoDate, overHint } from '@/features/lxcars/utils/plannerTime.js'

const props = defineProps({
    mechanics: { type: Array, required: true },   // [{ id, name }]
    dates: { type: Array, required: true },       // ISO-Daten der Woche
    statusColors: { type: Object, default: () => ({}) },
    highlightOrder: { type: Number, default: null },
    onDrop: { type: Function, default: null },
})

const emit = defineEmits(['block-click', 'cell-click', 'day-click', 'mechanic-click', 'absence-click'])

const { t, locale } = useI18n()
const planner = plannerStore()
const today = isoDate(new Date())

const mechanicIds = computed(() => props.mechanics.map(m => m.id))

const dayHeads = computed(() => props.dates.map(date => {
    const d = fromIso(date)
    return {
        date,
        isToday: date === today,
        weekday: d.toLocaleDateString(locale.value, { weekday: 'long' }),
        label: d.toLocaleDateString(locale.value, { day: '2-digit', month: '2-digit' }),
        holiday: planner.holidays[date] || '',
        total: planner.totals(mechanicIds.value, [date]),
    }
}))

function absenceView(info) {
    return info.away.map(a => {
        const cat = a.absence.category_id ? planner.categoryOf(a.absence.category_id) : null
        const vacation = a.absence.source === 'vacation'
        return {
            ...a,
            allDay: info.sched.off || (a.from <= info.sched.start && a.to >= info.sched.end),
            label: vacation ? t('PlannerView.absence.vacation') : (cat?.label || a.absence.title || t('PlannerView.absence.title')),
            color: vacation ? 'rgb(var(--v-theme-success))' : ((cat?.color || '').trim() || 'rgb(var(--v-theme-error))'),
            icon: vacation ? 'mdi-beach' : 'mdi-account-off-outline',
        }
    })
}

const rows = computed(() => props.mechanics.map(m => ({
    id: m.id,
    name: m.name,
    color: m.color || planner.colorOf(m.id),
    total: planner.totals([m.id], props.dates),
    cells: props.dates.map(date => {
        const info = planner.day(m.id, date)
        return { date, isToday: date === today, info, away: absenceView(info) }
    }),
})))

function chipTitle(it) {
    const b = it.block
    return [
        `${b.ordnumber} · ${b.customer_name || ''}`,
        [b.kennzeichen, b.vehicle].filter(Boolean).join(' · '),
        `${fmtTime(it.from)}–${fmtTime(it.to)} · ${t('PlannerView.planTime')} ${fmtDuration(b.minutes)} ${t('PlannerView.unit.hours')}`,
        it.clash ? '⚠ ' + t('PlannerView.conflict.overlap') : '',
        it.absent ? '⚠ ' + t('PlannerView.conflict.absent') : '',
    ].filter(Boolean).join('\n')
}

function onChipPointerDown(event, it, date) {
    if (!props.onDrop || !planner.can_plan) return
    beginPlannerDrag(event, {
        type: 'block',
        block: it.block,
        minutes: it.block.minutes,
        label: it.block.ordnumber,
        sub: it.block.customer_name || '',
        fromDate: date,
    }, props.onDrop)
}

function onChipClick(block) {
    if (wasJustDragged()) return
    emit('block-click', block)
}

function onCellClick(mechanicId, date) {
    if (wasJustDragged() || !planner.can_plan) return
    emit('cell-click', { mechanicId, date })
}

function isMoving(block) {
    return dragState.active && dragState.payload?.type === 'block' && dragState.payload.block.id === block.id
}

function isTarget(mechanicId, date) {
    const tg = dragState.target
    return dragState.active && !!tg && tg.date === date && tg.mechanicId === mechanicId
}
</script>

<style scoped>
.pwb {
    --pwb-name: 170px;
    --pwb-col-min: 150px;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    background: var(--oserp-surface);
    overflow: hidden;
}
.pwb__scroll {
    overflow: auto;
    max-height: calc(100vh - 230px);
    max-height: calc(100dvh - 230px);   /* Tablet: Höhe ohne die Browserleisten */
}
.pwb__grid {
    display: grid;
    grid-template-columns: var(--pwb-name) repeat(var(--pwb-cols), minmax(var(--pwb-col-min), 1fr));
    min-width: calc(var(--pwb-name) + var(--pwb-cols) * var(--pwb-col-min));
}
.pwb__corner,
.pwb__head {
    position: sticky;
    top: 0;
    z-index: 3;
    background: var(--oserp-section-head-bg);
    border-bottom: 1px solid var(--oserp-border);
    padding: var(--oserp-gap-sm);
}
.pwb__corner {
    left: 0;
    z-index: 4;
    display: flex;
    align-items: flex-end;
    font-size: 0.75rem;
    color: var(--oserp-text-muted);
}
.pwb__head {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
    border-left: 1px solid var(--oserp-border-soft);
    min-width: 0;
}
.pwb__head--today { background: var(--oserp-primary-soft); }
.pwb__head-title,
.pwb__name-btn {
    background: none;
    border: 0;
    padding: 0;
    color: inherit;
    cursor: pointer;
    text-align: left;
}
.pwb__head-title { display: flex; align-items: baseline; gap: var(--oserp-gap-sm); }
@media (hover: hover) {
    .pwb__head-title:hover .pwb__head-name,
    .pwb__name-btn:hover { color: var(--oserp-primary); }
}
.pwb__head-name { font-weight: 600; font-size: 0.9rem; }
.pwb__head-sub { font-size: 0.75rem; color: var(--oserp-text-muted); }
.pwb__note { font-size: 0.72rem; color: var(--oserp-text-muted); }

.pwb__name {
    box-shadow: inset 4px 0 0 var(--mech-color, transparent);
    position: sticky;
    left: 0;
    z-index: 2;
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-sm);
    background: var(--oserp-surface);
    border-top: 1px solid var(--oserp-border-soft);
    border-right: 1px solid var(--oserp-border-soft);
}
.pwb__name-btn {
    font-weight: 600;
    font-size: 0.9rem;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

.pwb__cell {
    display: flex;
    flex-direction: column;
    gap: 3px;
    min-height: 84px;
    padding: var(--oserp-gap-xs);
    border-top: 1px solid var(--oserp-border-soft);
    border-left: 1px solid var(--oserp-border-soft);
    min-width: 0;
    cursor: cell;
}
.pwb__cell--off { background: color-mix(in srgb, var(--oserp-text-muted) 10%, transparent); }
.pwb__cell--today { background: var(--oserp-primary-faint); }
.pwb__cell--target { box-shadow: inset 0 0 0 2px var(--oserp-primary); background: var(--oserp-primary-soft); }
.pwb__cell-head {
    display: flex;
    align-items: center;
    font-size: 0.7rem;
    color: var(--oserp-text-muted);
    font-variant-numeric: tabular-nums;
}
.pwb__pct { font-weight: 700; }
.pwb__pct--free,
.pwb__pct--good { color: rgb(var(--v-theme-success)); }
.pwb__pct--full { color: rgb(var(--v-theme-warning)); }
.pwb__pct--over { color: rgb(var(--v-theme-error)); }

.pwb__absence {
    display: flex;
    align-items: center;
    gap: 2px;
    padding: 2px var(--oserp-gap-xs);
    border-radius: var(--oserp-radius-sm);
    border-left: 3px solid var(--abs-color);
    background: color-mix(in srgb, var(--abs-color) 14%, transparent);
    color: var(--abs-color);
    font-size: 0.72rem;
    font-weight: 600;
    cursor: pointer;
}
.pwb__absence-label { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; flex: 1 1 auto; }
.pwb__absence-time { font-weight: 400; font-variant-numeric: tabular-nums; }

.pwb__chip {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    padding: 2px var(--oserp-gap-xs);
    border-radius: var(--oserp-radius-sm);
    border: 1px solid color-mix(in srgb, var(--block-accent) 45%, transparent);
    border-left: 4px solid var(--block-accent);
    background: color-mix(in srgb, var(--block-accent) 16%, var(--oserp-surface));
    font-size: 0.75rem;
    line-height: 1.3;
    cursor: grab;
    touch-action: pan-x pan-y;
    user-select: none;
    -webkit-user-select: none;
    -webkit-touch-callout: none;
    min-width: 0;
}
.pwb__dot,
.pwb__status {
    display: inline-block;
    border-radius: 50%;
    flex: 0 0 auto;
}
.pwb__dot { width: 10px; height: 10px; margin-right: 6px; }
.pwb__status { width: 8px; height: 8px; margin-right: 4px; box-shadow: 0 0 0 1px var(--oserp-surface); }
@media (hover: hover) { .pwb__chip:hover { box-shadow: 0 1px 4px rgba(0, 0, 0, 0.2); } }
.pwb__chip--moving { opacity: 0.35; }
/* Auftrag abgeschlossen, Block liegt noch in der Zukunft: belegt keine Zeit mehr */
.pwb__chip--stale { opacity: 0.45; text-decoration: line-through; }
.pwb__chip--clash { border-color: rgb(var(--v-theme-error)); border-left-color: rgb(var(--v-theme-error)); box-shadow: 0 0 0 1px rgb(var(--v-theme-error)); }
.pwb__chip--highlight { box-shadow: 0 0 0 3px var(--oserp-primary); }
.pwb__chip-time { font-variant-numeric: tabular-nums; color: var(--oserp-text-muted); flex: 0 0 auto; }
.pwb__chip-text { flex: 1 1 auto; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.pwb__chip-plan { flex: 0 0 auto; font-weight: 600; font-variant-numeric: tabular-nums; color: var(--oserp-text-muted); }
</style>
