<!-- src/features/lxcars/views/planner/components/planner-open-list.vue -->
<!--
    Offene Planungsliste: offene Werkstattaufträge, die noch nicht (oder noch
    nicht mit ihrer ganzen Vorgabezeit) im Kalender stehen. Mechaniker und
    Planzeit stehen an den Arbeitsanweisungen und lassen sich per Klick über
    den Dialog vormerken (ohne Termin); verbindlich terminiert wird durch
    Ziehen in den Kalender oder im selben Dialog mit Datum und Uhrzeit.
-->
<template>
    <section-card :title="t('PlannerView.open.title')" icon="mdi-clipboard-list-outline" plain class="pol">
        <template #actions>
            <v-chip size="small" variant="tonal" color="primary">{{ orders.length }}</v-chip>
        </template>
        <div class="pol__search">
            <v-text-field
                v-model="search"
                :placeholder="t('PlannerView.open.search')"
                prepend-inner-icon="mdi-magnify"
                density="compact"
                variant="outlined"
                hide-details
                clearable
            />
        </div>
        <div class="pol__hint">{{ t('PlannerView.open.hint') }}</div>
        <div class="pol__list" data-plan-scroll>
            <div
                v-for="o in visible"
                :key="o.oe_id"
                class="pol__item"
                :class="{ 'pol__item--moving': isMoving(o), 'pol__item--highlight': highlightOrder && o.oe_id === highlightOrder }"
                :style="{ '--block-accent': (o.mechanic_id && planner.colorOf(o.mechanic_id)) || 'var(--oserp-border)' }"
                :title="o.description || ''"
                @pointerdown="onPointerDown($event, o)"
                @click="onClick(o)"
            >
                <div class="pol__row">
                    <span v-if="statusColors[o.status]" class="pol__status" :style="{ background: statusColors[o.status] }" :title="o.status" />
                    <strong>{{ o.ordnumber }}</strong>
                    <v-chip v-if="o.partial" size="x-small" variant="tonal" color="warning" class="ml-1">
                        {{ t('PlannerView.open.rest') }}
                    </v-chip>
                    <v-spacer />
                    <span class="pol__time" :title="t('PlannerView.open.planTimeHint')">
                        <v-icon size="14">mdi-timer-outline</v-icon>
                        {{ o.rest > 0 ? fmtDuration(o.rest) : '–' }}
                    </span>
                </div>
                <div class="pol__line">{{ o.customer_name }}</div>
                <div class="pol__line pol__line--muted">{{ [o.kennzeichen, o.vehicle].filter(Boolean).join(' · ') }}</div>
                <div class="pol__row pol__row--meta">
                    <span v-if="o.mechanic_id" :title="t('PlannerView.open.mechanicHint')">
                        <span class="pol__dot" :style="{ background: planner.colorOf(o.mechanic_id) }" />
                        {{ planner.employeeName(o.mechanic_id) }}
                    </span>
                    <v-spacer />
                    <span v-if="o.bringetermin" :title="t('PlannerView.open.dropoff')">
                        <v-icon size="14">mdi-car-arrow-right</v-icon>
                        {{ shortDate(o.bringetermin) }}
                    </span>
                </div>
            </div>
            <div v-if="!visible.length" class="pol__empty">
                {{ orders.length ? t('PlannerView.open.noMatch') : t('PlannerView.open.empty') }}
            </div>
        </div>
    </section-card>
</template>

<script setup>
import { ref, computed } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'
import { dragState, beginPlannerDrag, wasJustDragged } from '@/features/lxcars/composables/usePlannerDrag.js'
import { fmtDuration, fromIso, DEFAULT_PLAN_MINUTES } from '@/features/lxcars/utils/plannerTime.js'

const props = defineProps({
    orders: { type: Array, required: true },
    statusColors: { type: Object, default: () => ({}) },
    highlightOrder: { type: Number, default: null },
    onDrop: { type: Function, default: null },
})

const emit = defineEmits(['plan'])

const { t, locale } = useI18n()
const planner = plannerStore()
const search = ref('')

// Der aus einem Auftrag heraus aufgerufene Auftrag steht oben, damit man ihn nicht suchen muss
const ordered = computed(() => {
    if (!props.highlightOrder) return props.orders
    return [...props.orders].sort((a, b) => (b.oe_id === props.highlightOrder) - (a.oe_id === props.highlightOrder))
})
const visible = computed(() => {
    const q = (search.value || '').trim().toLowerCase()
    if (!q) return ordered.value
    return ordered.value.filter(o =>
        [o.ordnumber, o.customer_name, o.kennzeichen, o.vehicle, o.description, o.mechanic_id ? planner.employeeName(o.mechanic_id) : '']
            .some(v => String(v || '').toLowerCase().includes(q)))
})

function shortDate(ts) {
    return fromIso(String(ts).slice(0, 10)).toLocaleDateString(locale.value, { day: '2-digit', month: '2-digit' })
}

function onPointerDown(event, order) {
    if (!props.onDrop || !planner.can_plan) return
    beginPlannerDrag(event, {
        type: 'order',
        order,
        minutes: order.rest > 0 ? order.rest : DEFAULT_PLAN_MINUTES,
        label: order.ordnumber,
        sub: order.customer_name || '',
    }, props.onDrop)
}

function onClick(order) {
    if (wasJustDragged() || !planner.can_plan) return
    emit('plan', order)
}

function isMoving(order) {
    return dragState.active && dragState.payload?.type === 'order' && dragState.payload.order.oe_id === order.oe_id
}
</script>

<style scoped>
.pol__search { padding: var(--oserp-gap-sm) var(--oserp-gap-sm) 0; }
.pol__hint {
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    font-size: 0.72rem;
    color: var(--oserp-text-muted);
}
.pol__list {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
    padding: 0 var(--oserp-gap-sm) var(--oserp-gap-sm);
    max-height: calc(100vh - 330px);
    max-height: calc(100dvh - 330px);   /* Tablet: Höhe ohne die Browserleisten */
    overflow-y: auto;
}
.pol__item {
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    border-radius: var(--oserp-radius-sm);
    border: 1px solid var(--oserp-border-soft);
    border-left: 4px solid var(--block-accent);
    background: var(--oserp-surface);
    font-size: 0.8rem;
    line-height: 1.35;
    cursor: grab;
    touch-action: pan-y;
    user-select: none;
    -webkit-user-select: none;
    -webkit-touch-callout: none;
}
@media (hover: hover) { .pol__item:hover { background: var(--oserp-primary-faint); } }
.pol__item--moving { opacity: 0.4; }
.pol__item--highlight { box-shadow: 0 0 0 2px var(--oserp-primary); }
.pol__row { display: flex; align-items: center; gap: var(--oserp-gap-xs); }
.pol__row--meta { font-size: 0.72rem; color: var(--oserp-text-muted); min-height: 0; }
.pol__time { font-weight: 600; font-variant-numeric: tabular-nums; white-space: nowrap; }
.pol__line { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.pol__line--muted { color: var(--oserp-text-muted); font-size: 0.74rem; }
.pol__empty {
    padding: var(--oserp-gap-lg) var(--oserp-gap-sm);
    text-align: center;
    font-size: 0.8rem;
    color: var(--oserp-text-muted);
}
.pol__status,
.pol__dot {
    display: inline-block;
    flex: 0 0 auto;
    border-radius: 50%;
}
.pol__status { width: 8px; height: 8px; }
.pol__dot { width: 10px; height: 10px; margin-right: 2px; vertical-align: -1px; }
</style>
