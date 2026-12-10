<!-- src/features/lxcars/views/planner/components/planner-block-dialog.vue -->
<!--
    Planungsblock anlegen oder bearbeiten: Auftrag, Mechaniker, Tag, Beginn und
    Planzeit. Das Ende ergibt sich aus der Planzeit und den Pausen des
    Mechanikers. Steht der Termin noch nicht fest, wird der Auftrag nur
    vorgemerkt: Mechaniker und Planzeit ohne Tag (er bleibt in der offenen
    Planung). Bei bestehenden Blöcken zeigt der Dialog den Soll-Ist-Vergleich
    des Auftrags; die Änderungshistorie der Planung steht bei jedem Auftrag.
    Gespeichert wird in der Ansicht (dort sitzt die Konfliktabfrage).
-->
<template>
    <v-dialog :model-value="modelValue" max-width="720" scrollable @update:model-value="$emit('update:modelValue', $event)">
        <v-card rounded="lg">
            <v-card-title class="d-flex align-center pa-4 pb-2">
                <v-icon color="primary" class="mr-2">mdi-calendar-clock</v-icon>
                <span class="text-subtitle-1 font-weight-bold">
                    {{ isNew ? t('PlannerView.block.newTitle') : t('PlannerView.block.editTitle', { number: info?.ordnumber || '' }) }}
                </span>
                <v-spacer />
                <v-btn icon="mdi-close" variant="text" size="small" :aria-label="t('PlannerView.cancel')" @click="$emit('update:modelValue', false)" />
            </v-card-title>

            <v-card-text class="pt-2">
                <!-- Auftrag -->
                <v-autocomplete
                    v-if="isNew"
                    v-model="form.oe_id"
                    v-model:search="orderSearch"
                    :items="orderItems"
                    item-title="title"
                    item-value="oe_id"
                    :label="t('PlannerView.block.order')"
                    :placeholder="t('PlannerView.block.orderSearchHint')"
                    :no-data-text="searching ? t('PlannerView.block.orderSearching') : t('PlannerView.block.orderSearchHint')"
                    :loading="searching"
                    no-filter
                    variant="outlined"
                    density="compact"
                    hide-details="auto"
                    autofocus
                    :disabled="readonly"
                    class="mb-3"
                />
                <div v-if="info" class="pbd__order">
                    <div class="pbd__order-main">
                        <strong>{{ info.ordnumber }}</strong>
                        <span v-if="info.customer_name"> · {{ info.customer_name }}</span>
                        <v-chip v-if="info.status" size="x-small" variant="flat" class="ml-2" :color="statusColors[info.status] || undefined">
                            {{ info.status }}
                        </v-chip>
                    </div>
                    <div class="pbd__muted">{{ [info.kennzeichen, info.vehicle].filter(Boolean).join(' · ') }}</div>
                    <div v-if="info.description" class="pbd__muted">{{ info.description }}</div>
                </div>

                <!-- Vormerken: Mechaniker und Planzeit ohne Tag -->
                <v-switch
                    v-if="isNew"
                    v-model="form.noDate"
                    :label="t('PlannerView.block.noDate')"
                    color="primary"
                    density="compact"
                    hide-details
                    :disabled="readonly"
                    class="mt-1"
                />
                <div v-if="reserving" class="pbd__muted">{{ t('PlannerView.block.reserveHint') }}</div>

                <!-- genug Luft nach oben: die Feldbeschriftung sitzt auf dem Rahmen -->
                <v-row density="compact" class="mt-3">
                    <v-col cols="12" sm="6">
                        <v-select
                            v-model="form.mechanic_id"
                            :items="planner.mechanics"
                            item-title="name"
                            item-value="id"
                            :label="t('PlannerView.mechanic')"
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                            :disabled="readonly"
                        />
                    </v-col>
                    <v-col v-if="!reserving" cols="12" sm="6">
                        <v-text-field
                            v-model="form.date"
                            type="date"
                            :label="t('PlannerView.block.date')"
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                            :disabled="readonly"
                        />
                    </v-col>
                    <v-col v-if="!reserving" cols="6" sm="4">
                        <v-text-field
                            v-model="form.start"
                            type="time"
                            step="300"
                            :label="t('PlannerView.block.start')"
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                            :disabled="readonly"
                        />
                    </v-col>
                    <v-col cols="6" :sm="reserving ? 6 : 4">
                        <v-text-field
                            v-model="form.plan"
                            :label="t('PlannerView.planTime')"
                            :hint="t('PlannerView.block.planHint')"
                            :error-messages="planError"
                            placeholder="1:30"
                            variant="outlined"
                            density="compact"
                            persistent-hint
                            :disabled="readonly"
                            @keydown.enter="save"
                        />
                    </v-col>
                    <v-col v-if="reserving && !hasOpenInstruction" cols="12">
                        <v-text-field
                            v-model="form.work"
                            :label="t('PlannerView.block.work')"
                            :hint="t('PlannerView.block.workHint')"
                            maxlength="500"
                            :disabled="readonly"
                            variant="outlined"
                            density="compact"
                            persistent-hint
                        />
                    </v-col>
                    <v-col v-if="!reserving" cols="12" sm="4" class="d-flex align-center">
                        <div v-if="endMinute !== null" class="pbd__end">
                            <div>{{ t('PlannerView.block.end') }} <strong>{{ endText }}</strong></div>
                            <div v-if="breakMinutes > 0" class="pbd__muted">{{ t('PlannerView.block.breaksIncluded', { time: fmtDuration(breakMinutes) }) }}</div>
                        </div>
                    </v-col>
                </v-row>

                <!-- Vorschlag: der nächste Platz, in den die Planzeit ganz hineinpasst -->
                <div v-if="!reserving && !readonly" class="pbd__suggest mt-2">
                    <v-btn
                        size="small"
                        variant="tonal"
                        prepend-icon="mdi-calendar-search-outline"
                        :disabled="!(planMin > 0)"
                        :loading="searchingSlot === 'all'"
                        @click="suggestSlot(false)"
                    >
                        {{ t('PlannerView.block.nextFree') }}
                    </v-btn>
                    <v-btn
                        v-if="form.mechanic_id"
                        size="small"
                        variant="text"
                        :disabled="!(planMin > 0)"
                        :loading="searchingSlot === 'one'"
                        @click="suggestSlot(true)"
                    >
                        {{ t('PlannerView.block.nextFreeFor', { name: planner.employeeName(form.mechanic_id) }) }}
                    </v-btn>
                    <span v-if="slotHint" class="pbd__muted">{{ slotHint }}</span>
                </div>

                <div v-if="info && planFromInstructions > 0" class="pbd__muted mt-1">
                    {{ t('PlannerView.block.instructionTime', { time: fmtDuration(planFromInstructions) }) }}
                    <a v-if="!readonly && planMin !== planFromInstructions" href="#" class="ml-1" @click.prevent="form.plan = fmtDuration(planFromInstructions)">
                        {{ t('PlannerView.block.useInstructionTime') }}
                    </a>
                </div>

                <!-- Mechanikerwechsel bei einem begonnenen Auftrag: die erfasste Zeit wandert nicht mit -->
                <v-alert v-if="switchHint" type="info" variant="tonal" density="compact" class="mt-3">{{ switchHint }}</v-alert>

                <!-- Hinweise aus der Planung: Überschneidung, Abwesenheit, Arbeitszeit -->
                <v-alert
                    v-for="(w, i) in warnings"
                    :key="i"
                    :type="w.soft ? 'info' : 'warning'"
                    variant="tonal"
                    density="compact"
                    class="mt-3"
                >
                    {{ w.text }}
                </v-alert>

                <!-- Soll-Ist-Vergleich -->
                <template v-if="!isNew && block">
                    <div class="pbd__section">{{ t('PlannerView.compare.title') }}</div>
                    <div class="pbd__kpis">
                        <div class="pbd__kpi">
                            <div class="pbd__kpi-label">{{ t('PlannerView.compare.scheduled') }}</div>
                            <div class="pbd__kpi-value">{{ fmtDuration(block.order_scheduled) }}</div>
                            <div class="pbd__muted">
                                {{ t('PlannerView.compare.blocks', { n: block.block_count }) }}
                                <template v-if="Number(block.order_initial) !== Number(block.order_scheduled)">
                                    · {{ t('PlannerView.compare.initial', { time: fmtDuration(block.order_initial) }) }}
                                </template>
                            </div>
                        </div>
                        <div class="pbd__kpi">
                            <div class="pbd__kpi-label">{{ t('PlannerView.compare.instructions') }}</div>
                            <div class="pbd__kpi-value">{{ fmtDuration(block.order_planned) }}</div>
                            <div class="pbd__muted">{{ t('PlannerView.compare.done', { done: block.instructions_done, total: block.instructions_total }) }}</div>
                        </div>
                        <div class="pbd__kpi">
                            <div class="pbd__kpi-label">{{ t('PlannerView.compare.actual') }}</div>
                            <div class="pbd__kpi-value">{{ fmtDuration(block.order_actual) }}</div>
                            <div class="pbd__muted">{{ t('PlannerView.compare.actualOf', { name: planner.employeeName(block.mechanic_id), time: fmtDuration(block.actual_minutes) }) }}</div>
                        </div>
                        <div class="pbd__kpi" :class="deviationClass">
                            <div class="pbd__kpi-label">{{ t('PlannerView.compare.deviation') }}</div>
                            <template v-if="deviationRunning">
                                <div class="pbd__kpi-value">–</div>
                                <div class="pbd__muted">{{ t('PlannerView.compare.running') }}</div>
                            </template>
                            <template v-else-if="block.order_actual > 0">
                                <div class="pbd__kpi-value">{{ deviation > 0 ? '+' : '' }}{{ fmtDuration(deviation) }}</div>
                                <div class="pbd__muted">{{ t('PlannerView.compare.minutes', { n: (deviation > 0 ? '+' : '') + deviation }) }}</div>
                            </template>
                            <template v-else>
                                <div class="pbd__kpi-value">–</div>
                                <div class="pbd__muted">{{ t('PlannerView.compare.noActual') }}</div>
                            </template>
                        </div>
                    </div>
                </template>

                <!-- Änderungshistorie (auch für einen Auftrag, der gerade keinen Block hat) -->
                <template v-if="(!isNew && block) || (isNew && info && (historyLoading || history.length || !historyAvailable))">
                    <div class="pbd__section d-flex align-center">
                        {{ t('PlannerView.history.title') }}
                        <v-progress-circular v-if="historyLoading" indeterminate size="14" width="2" class="ml-2" />
                    </div>
                    <div v-if="!historyLoading && !historyAvailable" class="pbd__muted">{{ t('PlannerView.history.unavailable') }}</div>
                    <div v-else-if="!historyLoading && !history.length" class="pbd__muted">{{ t('PlannerView.history.empty') }}</div>
                    <div v-for="h in history" :key="h.id" class="pbd__hist">
                        <div class="pbd__hist-head">
                            <v-icon size="14" class="mr-1">{{ h.icon }}</v-icon>
                            <strong>{{ h.title }}</strong>
                            <v-chip v-if="h.forced" size="x-small" variant="tonal" color="warning" class="ml-2">{{ t('PlannerView.history.forced') }}</v-chip>
                            <v-spacer />
                            <span class="pbd__muted">{{ h.when }} · {{ h.who }}</span>
                        </div>
                        <div v-for="(line, i) in h.lines" :key="i" class="pbd__hist-line">{{ line }}</div>
                    </div>
                </template>
            </v-card-text>

            <v-card-actions class="px-4 pb-4 flex-wrap ga-2">
                <v-btn v-if="!isNew && !readonly" variant="text" color="error" prepend-icon="mdi-calendar-remove" @click="$emit('delete', block)">
                    {{ t('PlannerView.block.unschedule') }}
                </v-btn>
                <v-btn v-if="info" variant="text" prepend-icon="mdi-open-in-new" @click="$emit('open-order', info.oe_id)">
                    {{ t('PlannerView.block.openOrder') }}
                </v-btn>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('PlannerView.cancel') }}</v-btn>
                <v-btn v-if="!readonly" color="primary" variant="flat" :disabled="!valid" :loading="saving" @click="save">
                    {{ reserving ? t('PlannerView.block.reserve') : (isNew ? t('PlannerView.block.schedule') : t('PlannerView.save')) }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'
import {
    fmtTime, fmtDuration, parseDuration, toMin, blockEnd, splitTs, fromIso, DEFAULT_PLAN_MINUTES,
} from '@/features/lxcars/utils/plannerTime.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    block: { type: Object, default: null },        // bestehender Block oder null
    preset: { type: Object, default: null },       // neu: { oe_id, mechanicId, date, minute, minutes }
    statusColors: { type: Object, default: () => ({}) },
    saving: { type: Boolean, default: false },
    // (form) => [{ text, soft }] — Hinweise der Ansicht zu Konflikten am gewählten Platz
    check: { type: Function, default: null },
})

const emit = defineEmits(['update:modelValue', 'save', 'reserve', 'delete', 'open-order'])

const { t, locale } = useI18n()
const planner = plannerStore()

const form = ref({ oe_id: null, mechanic_id: null, date: '', start: '08:00', plan: '1:00', noDate: false, work: '' })
const history = ref([])
const historyLoading = ref(false)
const historyAvailable = ref(true)   // false: die Firmen-DB führt kein Änderungsprotokoll

const isNew = computed(() => !props.block)
/** Ohne Planungsrecht (Server) ist der Dialog nur eine Ansicht: Felder gesperrt, kein Speichern/Löschen */
const readonly = computed(() => !planner.can_plan)
/** Vormerken: Mechaniker und Planzeit ohne Termin */
const reserving = computed(() => isNew.value && form.value.noDate)

// ── Auftrag wählen ─────────────────────────────────────────────────────────
// Zur Auswahl stehen die geladenen offenen Aufträge; die Suche findet auch
// alle übrigen offenen Aufträge (noch ohne Arbeitsanweisung, schon eingeplant).
const orderSearch = ref('')
const found = ref([])
const searching = ref(false)
let searchTimer = null
let searchToken = 0

function orderTitle(o) {
    return [o.ordnumber, o.customer_name, o.kennzeichen].filter(Boolean).join(' · ')
}
function plain(v) {
    return String(v || '').toUpperCase().replace(/[^A-Z0-9]/g, '')
}

const known = computed(() => {
    const ids = new Set(planner.allOrders.map(o => o.oe_id))
    return [...planner.allOrders, ...found.value.filter(o => !ids.has(o.oe_id))]
})

const orderItems = computed(() => {
    const q = (orderSearch.value || '').trim().toLowerCase()
    const chosen = known.value.find(o => o.oe_id === form.value.oe_id)
    const list = !q || (chosen && orderTitle(chosen).toLowerCase() === q)
        ? known.value
        : known.value.filter(o => orderTitle(o).toLowerCase().includes(q)
            || (plain(q).length >= 2 && plain(o.kennzeichen).includes(plain(q))))
    return list.map(o => ({ oe_id: o.oe_id, title: orderTitle(o) }))
})

watch(orderSearch, (text) => {
    clearTimeout(searchTimer)
    const q = (text || '').trim()
    const chosen = known.value.find(o => o.oe_id === form.value.oe_id)
    if (!isNew.value || !props.modelValue || q.length < 2 || (chosen && orderTitle(chosen) === q)) {
        searching.value = false
        return
    }
    searching.value = true
    searchTimer = setTimeout(async () => {
        const token = ++searchToken
        try {
            const rows = await planner.searchOrders(q)
            if (token !== searchToken) return
            // der gewählte Auftrag bleibt in der Liste, auch wenn die neue Suche ihn nicht mehr trifft
            const keep = found.value.filter(o => o.oe_id === form.value.oe_id && !rows.some(r => r.oe_id === o.oe_id))
            found.value = [...keep, ...rows]
        } catch (e) {
            /* die geladenen Aufträge bleiben wählbar */
        } finally {
            if (token === searchToken) searching.value = false
        }
    }, 250)
})

/** Auftrag hinter dem Formular: der Block selbst oder der gewählte offene Auftrag */
const info = computed(() => {
    if (props.block) return props.block
    return known.value.find(o => o.oe_id === form.value.oe_id) || null
})

/** Ohne offene Arbeitsanweisung braucht die Vormerkung einen Text für die neue Anweisung */
const hasOpenInstruction = computed(() =>
    !!info.value && Number(info.value.instructions_total) > Number(info.value.instructions_done))

const planFromInstructions = computed(() => {
    if (!info.value) return 0
    return props.block ? Number(props.block.order_planned) || 0 : Number(info.value.rest) || 0
})

const planMin = computed(() => parseDuration(form.value.plan))
const startMin = computed(() => toMin(form.value.start))
const planError = computed(() => {
    if (!form.value.plan) return ''
    return planMin.value === null || planMin.value < 5 || planMin.value > 6000 ? t('PlannerView.block.planInvalid') : ''
})

const sched = computed(() => (form.value.mechanic_id && form.value.date
    ? planner.scheduleOf(form.value.mechanic_id, form.value.date)
    : null))

const endMinute = computed(() => {
    if (startMin.value === null || !planMin.value || planError.value) return null
    return blockEnd(startMin.value, planMin.value, sched.value && !sched.value.off ? sched.value.breaks : [])
})
const breakMinutes = computed(() => (endMinute.value === null ? 0 : endMinute.value - startMin.value - planMin.value))
const endText = computed(() => {
    if (endMinute.value === null) return ''
    return endMinute.value >= 1440
        ? fmtTime(endMinute.value - 1440) + ' ' + t('PlannerView.block.nextDay')
        : fmtTime(endMinute.value)
})

const valid = computed(() => {
    if (!info.value || planError.value) return false
    if (reserving.value) {
        return (!!form.value.mechanic_id || !!planMin.value)
            && (hasOpenInstruction.value || !!(form.value.work || '').trim())
    }
    return !!form.value.mechanic_id && /^\d{4}-\d{2}-\d{2}$/.test(form.value.date)
        && startMin.value !== null && !!planMin.value
})

const warnings = computed(() => {
    if (reserving.value || !valid.value || !props.check) return []
    return props.check({
        id: props.block?.id || null,
        mechanicId: form.value.mechanic_id,
        date: form.value.date,
        startMinute: startMin.value,
        endMinute: endMinute.value,
    })
})

/** Der Block wechselt den Mechaniker, der bisherige hat aber schon Zeit erfasst */
const switchHint = computed(() => {
    const b = props.block
    if (!b || readonly.value || !form.value.mechanic_id || !(Number(b.actual_minutes) > 0)) return ''
    if (Number(form.value.mechanic_id) === Number(b.mechanic_id)) return ''
    return t('PlannerView.block.actualStays', { name: planner.employeeName(b.mechanic_id), time: fmtDuration(b.actual_minutes) })
})

const deviation = computed(() => (props.block ? Number(props.block.order_actual) - Number(props.block.order_scheduled) : 0))
// Der Auftrag läuft noch und liegt unter dem Soll: die Abweichung steht erst am Ende fest
const deviationRunning = computed(() => {
    const b = props.block
    if (!b || !(b.order_actual > 0)) return false
    const done = b.instructions_total > 0 && b.instructions_done >= b.instructions_total
    return !done && Number(b.order_actual) <= Number(b.order_scheduled)
})
const deviationClass = computed(() => {
    if (!props.block || !(props.block.order_actual > 0) || deviationRunning.value) return ''
    return deviation.value > 0 ? 'pbd__kpi--over' : 'pbd__kpi--under'
})

// ── Nächster freier Platz ──────────────────────────────────────────────────
const searchingSlot = ref('')   // '' | 'all' | 'one'
const slotHint = ref('')

/** Trägt den nächsten freien Platz ein: bei allen Mechanikern oder nur beim gewählten */
let slotToken = 0   // wird der Dialog inzwischen neu geöffnet, verfällt die laufende Suche
async function suggestSlot(onlySelected) {
    if (readonly.value || !(planMin.value > 0) || searchingSlot.value) return
    const token = ++slotToken
    const ids = onlySelected ? [Number(form.value.mechanic_id)] : planner.mechanics.map(m => m.id)
    searchingSlot.value = onlySelected ? 'one' : 'all'
    slotHint.value = ''
    try {
        const slot = await planner.findFreeSlot({
            mechanicIds: ids,
            from: form.value.date,
            minutes: planMin.value,
            excludeBlockId: props.block?.id || null,
        })
        if (token !== slotToken) return
        if (!slot) {
            slotHint.value = t('PlannerView.block.nextFreeNone')
            return
        }
        form.value.date = slot.date
        form.value.start = fmtTime(slot.minute)
        form.value.mechanic_id = slot.mechanicId
        slotHint.value = t('PlannerView.block.nextFreeFound', {
            date: fromIso(slot.date).toLocaleDateString(locale.value, { weekday: 'long', day: '2-digit', month: '2-digit', year: 'numeric' }),
            time: fmtTime(slot.minute),
            name: planner.employeeName(slot.mechanicId),
        })
    } catch (e) {
        if (token === slotToken) slotHint.value = e?.message || t('PlannerView.error.load')
    } finally {
        if (token === slotToken) searchingSlot.value = ''
    }
}

function save() {
    if (readonly.value || !valid.value) return
    if (reserving.value) {
        emit('reserve', {
            oe_id: info.value.oe_id,
            mechanicId: form.value.mechanic_id || null,
            minutes: planMin.value || 0,
            description: hasOpenInstruction.value ? '' : (form.value.work || '').trim(),
        })
        return
    }
    emit('save', {
        id: props.block?.id || null,
        version: props.block?.version || null,   // Stand, mit dem der Dialog geöffnet wurde
        oe_id: info.value.oe_id,
        mechanicId: form.value.mechanic_id,
        date: form.value.date,
        startMinute: startMin.value,
        minutes: planMin.value,
    })
}

// ── Historie ───────────────────────────────────────────────────────────────
function fmtWhen(ts) {
    const { date, min } = splitTs(String(ts).replace(' ', 'T'))
    return fromIso(date).toLocaleDateString(locale.value, { weekday: 'short', day: '2-digit', month: '2-digit' }) + ' ' + fmtTime(min)
}

function span(start, end) {
    if (!start) return ''
    const e = end ? splitTs(end) : null
    return fmtWhen(start) + (e ? '–' + fmtTime(e.min) : '')
}

function planOf(duration) {
    const m = toMin(duration)
    return m === null ? '' : fmtDuration(m) + ' ' + t('PlannerView.unit.hours')
}

function describe(row) {
    const c = row.changes || {}
    const lines = []
    const base = {
        id: row.id,
        when: new Date(String(row.itime).replace(' ', 'T')).toLocaleString(locale.value, { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }),
        who: row.actor_name || t('PlannerView.history.system'),
        forced: !!c.forced,
    }
    if (c.reserved) {
        lines.push([
            c.mechanic_id?.new ? planner.employeeName(c.mechanic_id.new) : '',
            c.planned ? fmtDuration(c.planned.new) + ' ' + t('PlannerView.unit.hours') : '',
        ].filter(Boolean).join(' · '))
        return { ...base, icon: 'mdi-clipboard-clock-outline', title: t('PlannerView.history.reserved'), lines }
    }
    if (row.action === 'INSERT') {
        lines.push([span(c.dtstart?.new, c.dtend?.new), c.mechanic_id ? planner.employeeName(c.mechanic_id.new) : '', planOf(c.duration?.new)].filter(Boolean).join(' · '))
        return { ...base, icon: 'mdi-calendar-plus', title: t('PlannerView.history.scheduled'), lines }
    }
    if (row.action === 'DELETE') {
        lines.push([span(c.dtstart?.old, c.dtend?.old), c.mechanic_id ? planner.employeeName(c.mechanic_id.old) : '', planOf(c.duration?.old)].filter(Boolean).join(' · '))
        return { ...base, icon: 'mdi-calendar-remove', title: t('PlannerView.history.unscheduled'), lines }
    }
    if (c.dtstart) lines.push(t('PlannerView.history.start') + ': ' + fmtWhen(c.dtstart.old) + ' → ' + fmtWhen(c.dtstart.new))
    else if (c.dtend) lines.push(t('PlannerView.history.end') + ': ' + fmtWhen(c.dtend.old) + ' → ' + fmtWhen(c.dtend.new))
    if (c.mechanic_id) lines.push(t('PlannerView.mechanic') + ': ' + planner.employeeName(c.mechanic_id.old) + ' → ' + planner.employeeName(c.mechanic_id.new))
    if (c.duration) lines.push(t('PlannerView.planTime') + ': ' + planOf(c.duration.old) + ' → ' + planOf(c.duration.new))
    return { ...base, icon: 'mdi-calendar-edit', title: t('PlannerView.history.changed'), lines }
}

let historyToken = 0
async function loadHistory(oeId) {
    const token = ++historyToken
    historyLoading.value = true
    history.value = []
    try {
        const res = await planner.loadHistory(oeId)
        if (token === historyToken) {
            historyAvailable.value = res.available
            history.value = res.history.map(describe)
        }
    } catch (e) {
        if (token === historyToken) history.value = []
    } finally {
        if (token === historyToken) historyLoading.value = false
    }
}

// ── Öffnen: Formular füllen ────────────────────────────────────────────────
watch(() => props.modelValue, (open) => {
    slotToken++
    searchingSlot.value = ''
    slotHint.value = ''
    if (!open) return
    if (props.block) {
        const s = splitTs(props.block.dtstart)
        form.value = {
            oe_id: props.block.oe_id,
            mechanic_id: props.block.mechanic_id,
            date: s.date,
            start: fmtTime(s.min),
            plan: fmtDuration(props.block.minutes),
            noDate: false,
            work: '',
        }
        loadHistory(props.block.oe_id)
    } else {
        const p = props.preset || {}
        historyToken++
        history.value = []
        historyLoading.value = false
        found.value = []
        orderSearch.value = ''
        form.value = {
            oe_id: p.oe_id || null,
            mechanic_id: p.mechanicId || null,
            date: p.date || '',
            start: fmtTime(p.minute ?? planner.company.start),
            plan: fmtDuration(p.minutes || DEFAULT_PLAN_MINUTES),
            noDate: false,
            work: '',
        }
        if (p.oe_id) onOrderChosen(p.oe_id)
    }
}, { immediate: true })

/** Neuer Block: der gewählte Auftrag bringt Vorgabezeit, Mechaniker und seinen Planungsverlauf mit */
function onOrderChosen(id) {
    const o = known.value.find(x => x.oe_id === id)
    if (o) {
        if (o.rest > 0 && !(props.preset?.minutes && props.preset?.oe_id === id)) form.value.plan = fmtDuration(o.rest)
        if (!form.value.mechanic_id && o.mechanic_id) form.value.mechanic_id = o.mechanic_id
    }
    loadHistory(id)
}
watch(() => form.value.oe_id, (id, before) => {
    if (!isNew.value || !props.modelValue || id === before) return
    if (id) onOrderChosen(id)
    else { historyToken++; history.value = []; historyLoading.value = false }
})
</script>

<style scoped>
.pbd__order {
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-primary-faint);
    border: 1px solid var(--oserp-border-soft);
}
.pbd__muted { font-size: 0.78rem; color: var(--oserp-text-muted); }
.pbd__suggest { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs) var(--oserp-gap-sm); }
.pbd__end { font-size: 0.9rem; }
.pbd__section {
    margin-top: var(--oserp-gap-lg);
    margin-bottom: var(--oserp-gap-sm);
    font-size: var(--oserp-section-title-size);
    font-weight: var(--oserp-section-title-weight);
}
.pbd__kpis {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(140px, 1fr));
    gap: var(--oserp-gap-sm);
}
.pbd__kpi {
    padding: var(--oserp-gap-sm);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
}
.pbd__kpi-label { font-size: 0.72rem; color: var(--oserp-text-muted); }
.pbd__kpi-value { font-size: 1.25rem; font-weight: 600; font-variant-numeric: tabular-nums; }
.pbd__kpi--over .pbd__kpi-value { color: rgb(var(--v-theme-error)); }
.pbd__kpi--under .pbd__kpi-value { color: rgb(var(--v-theme-success)); }
.pbd__hist {
    padding: var(--oserp-gap-xs) 0;
    border-top: 1px solid var(--oserp-border-soft);
    font-size: 0.8rem;
}
.pbd__hist-head { display: flex; align-items: center; flex-wrap: wrap; }
.pbd__hist-line { padding-left: 18px; color: var(--oserp-text-muted); font-variant-numeric: tabular-nums; }
</style>
