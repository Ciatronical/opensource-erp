<!-- src/features/lxcars/views/planner/components/planner-month-grid.vue -->
<!--
    Monatsübersicht des Werkstattplaners für die langfristige Vorausplanung:
    je Tag die Auslastung der gewählten Mechaniker, die eingeplanten Aufträge
    in der Farbe ihres Mechanikers, Abwesenheiten und Konflikte. Ein Klick auf
    den Tag öffnet ihn, ein Klick auf einen Auftrag dessen Block. Blöcke lassen
    sich auf einen anderen Tag ziehen (Mechaniker und Uhrzeit bleiben), Aufträge
    aus der offenen Planungsliste auf einen Tag.
-->
<template>
    <div class="pmg">
        <!-- Legende: welche Farbe gehört zu welchem Mechaniker -->
        <div class="pmg__legend">
            <span v-for="m in mechanics" :key="m.id" class="pmg__legend-item">
                <span class="pmg__dot" :style="{ background: m.color }" />{{ m.name }}
            </span>
        </div>
        <div class="pmg__head">
            <div class="pmg__kw">{{ t('PlannerView.weekShort') }}</div>
            <div v-for="name in weekdayNames" :key="name" class="pmg__weekday">{{ name }}</div>
        </div>
        <div v-for="week in weeks" :key="week.start" class="pmg__week">
            <button type="button" class="pmg__kw pmg__kw-btn" :title="t('PlannerView.openWeek')" @click="$emit('week-click', week.start)">
                {{ week.number }}
            </button>
            <div
                v-for="d in week.days"
                :key="d.date"
                class="pmg__day"
                :class="{
                    'pmg__day--other': !d.inMonth,
                    'pmg__day--today': d.isToday,
                    'pmg__day--off': d.total.capacity === 0 && d.total.count === 0,
                    'pmg__day--target': isTarget(d.date),
                }"
                data-plan-drop
                :data-date="d.date"
                data-mechanic=""
                @click="onDayClick(d.date)"
            >
                <div class="pmg__day-top">
                    <span class="pmg__num">{{ d.num }}</span>
                    <span v-if="d.holiday" class="pmg__holiday" :title="d.holiday">{{ d.holiday }}</span>
                    <v-spacer />
                    <v-icon v-if="d.total.clashes" size="16" color="error" :title="t('PlannerView.conflict.count', { n: d.total.clashes })">mdi-alert</v-icon>
                </div>
                <planner-load v-if="d.total.capacity > 0 || d.total.count > 0" :load="d.total" />
                <!-- die ersten Aufträge des Tages, Farbe = Mechaniker -->
                <div
                    v-for="it in d.shown"
                    :key="it.block.id"
                    class="pmg__chip"
                    :class="{
                        'pmg__chip--clash': it.clash || it.absent,
                        'pmg__chip--stale': it.stale,
                        'pmg__chip--moving': isMoving(it.block),
                        'pmg__chip--highlight': highlightOrder && it.block.oe_id === highlightOrder,
                    }"
                    :style="{ '--block-accent': planner.colorOf(it.block.mechanic_id) || 'var(--oserp-primary)' }"
                    :title="chipTitle(it)"
                    @pointerdown="onChipPointerDown($event, it, d.date)"
                    @click.stop="onChipClick(it.block)"
                >
                    <span class="pmg__chip-time">{{ fmtTime(it.from) }}</span>
                    <span class="pmg__chip-text">{{ it.block.kennzeichen || it.block.ordnumber }}</span>
                </div>
                <div class="pmg__meta">
                    <span v-if="d.items.length > d.shown.length">
                        {{ t('PlannerView.month.more', { n: d.items.length - d.shown.length }) }}
                    </span>
                    <span v-else-if="d.total.count && !d.shown.length">
                        <v-icon size="14">mdi-car-wrench</v-icon>
                        {{ t('PlannerView.month.orders', { n: d.total.count }) }}
                    </span>
                    <span v-if="d.absent" class="pmg__absent">
                        <v-icon size="14">mdi-account-off-outline</v-icon>
                        {{ t('PlannerView.month.absent', { n: d.absent }) }}
                    </span>
                </div>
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
import { fromIso, isoDate, addDays, isoWeek, fmtTime, fmtDuration } from '@/features/lxcars/utils/plannerTime.js'

const MAX_CHIPS = 4   // so viele Aufträge zeigt ein Tag, der Rest steht als „+ n weitere"

const props = defineProps({
    mechanics: { type: Array, required: true },   // [{ id, name, color }]
    dates: { type: Array, required: true },       // volle Wochen, die den Monat abdecken
    month: { type: String, required: true },      // „2026-12"
    highlightOrder: { type: Number, default: null },
    onDrop: { type: Function, default: null },
})

const emit = defineEmits(['day-click', 'week-click', 'block-click'])

const { t, locale } = useI18n()
const planner = plannerStore()
const today = isoDate(new Date())

const mechanicIds = computed(() => props.mechanics.map(m => m.id))

const weekdayNames = computed(() => {
    const monday = props.dates[0]
    return monday
        ? Array.from({ length: 7 }, (_, i) => fromIso(addDays(monday, i)).toLocaleDateString(locale.value, { weekday: 'short' }))
        : []
})

const weeks = computed(() => {
    const out = []
    for (let i = 0; i < props.dates.length; i += 7) {
        const slice = props.dates.slice(i, i + 7)
        out.push({
            start: slice[0],
            number: isoWeek(slice[0]),
            days: slice.map(date => {
                // abwesend = Mechaniker, die an ihrem Arbeitstag ganz fehlen
                let absent = 0
                const items = []
                for (const id of mechanicIds.value) {
                    const info = planner.day(id, date)
                    if (!info.sched.off && info.away.length && info.capacity === 0) absent++
                    items.push(...info.items)
                }
                items.sort((a, b) => a.from - b.from || a.block.id - b.block.id)
                return {
                    items,
                    shown: items.slice(0, MAX_CHIPS),
                    date,
                    num: fromIso(date).getDate(),
                    inMonth: date.slice(0, 7) === props.month,
                    isToday: date === today,
                    holiday: planner.holidays[date] || '',
                    total: planner.totals(mechanicIds.value, [date]),
                    absent,
                }
            }),
        })
    }
    return out
})

function onDayClick(date) {
    if (wasJustDragged()) return
    emit('day-click', date)
}

function chipTitle(it) {
    const b = it.block
    return [
        `${b.ordnumber} · ${b.customer_name || ''}`,
        [b.kennzeichen, b.vehicle].filter(Boolean).join(' · '),
        `${fmtTime(it.from)}–${fmtTime(it.to)} · ${t('PlannerView.planTime')} ${fmtDuration(b.minutes)} ${t('PlannerView.unit.hours')}`,
        planner.employeeName(b.mechanic_id),
        it.clash ? '⚠ ' + t('PlannerView.conflict.overlap') : '',
        it.absent ? '⚠ ' + t('PlannerView.conflict.absent') : '',
    ].filter(Boolean).join('\n')
}

// Block auf einen anderen Tag ziehen: Mechaniker und Uhrzeit bleiben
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

function isMoving(block) {
    return dragState.active && dragState.payload?.type === 'block' && dragState.payload.block.id === block.id
}

function isTarget(date) {
    return dragState.active && dragState.target?.date === date && dragState.target?.mechanicId === null
}
</script>

<style scoped>
.pmg {
    --pmg-kw: 38px;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    background: var(--oserp-surface);
    overflow: hidden;
}
.pmg__head,
.pmg__week {
    display: grid;
    grid-template-columns: var(--pmg-kw) repeat(7, minmax(0, 1fr));
}
.pmg__head {
    background: var(--oserp-section-head-bg);
    border-bottom: 1px solid var(--oserp-border);
    font-size: 0.78rem;
    font-weight: 600;
}
.pmg__weekday { padding: var(--oserp-gap-sm); border-left: 1px solid var(--oserp-border-soft); }
.pmg__kw {
    display: flex;
    align-items: center;
    justify-content: center;
    font-size: 0.72rem;
    color: var(--oserp-text-muted);
}
.pmg__kw-btn {
    background: none;
    border: 0;
    border-top: 1px solid var(--oserp-border-soft);
    cursor: pointer;
}
@media (hover: hover) { .pmg__kw-btn:hover { color: var(--oserp-primary); background: var(--oserp-primary-faint); } }
.pmg__day {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
    min-height: 96px;
    padding: var(--oserp-gap-sm);
    border-top: 1px solid var(--oserp-border-soft);
    border-left: 1px solid var(--oserp-border-soft);
    cursor: pointer;
    min-width: 0;
}
@media (hover: hover) { .pmg__day:hover { background: var(--oserp-primary-faint); } }
.pmg__day--off { background: color-mix(in srgb, var(--oserp-text-muted) 9%, transparent); }
.pmg__day--other { opacity: 0.55; }
.pmg__day--today { box-shadow: inset 0 0 0 2px var(--oserp-primary); }
.pmg__day--target { background: var(--oserp-primary-soft); box-shadow: inset 0 0 0 2px var(--oserp-primary); }
.pmg__day-top { display: flex; align-items: center; gap: var(--oserp-gap-xs); min-width: 0; }
.pmg__num { font-weight: 600; font-size: 0.9rem; }
.pmg__holiday {
    font-size: 0.7rem;
    color: var(--oserp-text-muted);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}
.pmg__meta {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
    font-size: 0.72rem;
    color: var(--oserp-text-muted);
}
.pmg__absent { color: rgb(var(--v-theme-error)); }
.pmg__legend {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs) var(--oserp-gap);
    padding: var(--oserp-gap-sm);
    border-bottom: 1px solid var(--oserp-border-soft);
    font-size: 0.78rem;
}
.pmg__legend-item { display: inline-flex; align-items: center; white-space: nowrap; }
.pmg__dot { display: inline-block; width: 10px; height: 10px; margin-right: 6px; border-radius: 50%; flex: 0 0 auto; }
.pmg__chip {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    padding: 1px var(--oserp-gap-xs);
    border-radius: var(--oserp-radius-sm);
    border-left: 4px solid var(--block-accent);
    background: color-mix(in srgb, var(--block-accent) 18%, var(--oserp-surface));
    font-size: 0.72rem;
    line-height: 1.35;
    cursor: grab;
    touch-action: pan-x pan-y;
    user-select: none;
    -webkit-user-select: none;
    -webkit-touch-callout: none;
    min-width: 0;
}
@media (hover: hover) { .pmg__chip:hover { box-shadow: 0 1px 4px rgba(0, 0, 0, 0.2); } }
.pmg__chip--moving { opacity: 0.35; }
.pmg__chip--stale { opacity: 0.45; text-decoration: line-through; }
.pmg__chip--clash { box-shadow: 0 0 0 1px rgb(var(--v-theme-error)); }
.pmg__chip--highlight { box-shadow: 0 0 0 2px var(--oserp-primary); }
.pmg__chip-time { flex: 0 0 auto; font-variant-numeric: tabular-nums; color: var(--oserp-text-muted); }
.pmg__chip-text { flex: 1 1 auto; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
</style>
