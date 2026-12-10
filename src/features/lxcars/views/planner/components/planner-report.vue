<!-- src/features/lxcars/views/planner/components/planner-report.vue -->
<!--
    Auswertung des Werkstattplaners für den sichtbaren Zeitraum:
    Auslastung je Mechaniker (verfügbare Zeit gegen geplante Zeit) und der
    Soll-Ist-Vergleich je Auftrag und Mechaniker.

    Soll ist die eingeplante Zeit des Mechanikers für den ganzen Auftrag (alle
    seine Blöcke, auch außerhalb des Zeitraums), Ist die von ihm erfasste Zeit.
    Die Ist-Zeit hat kein Datum — verglichen wird darum immer der ganze Auftrag,
    sonst entstünden bei Aufträgen über die Wochengrenze falsche Abweichungen.
    Wurde die Planzeit nachträglich geändert, steht die ursprüngliche dabei
    (Stand am Ende des ersten Planungstages). Hat ein Mechaniker Zeit an einem
    Auftrag erfasst, an dem er keinen Block (mehr) hat — etwa nach einem
    Mechanikerwechsel —, steht sie bei ihm als „Ist ohne Plan": Sie zählt zu
    seiner Ist-Zeit, aber nicht zur Abweichung.
    Die Abweichung zählt nur Aufträge, an denen schon Zeit erfasst wurde —
    und erst, wenn sie feststeht: der Auftrag ist fertig oder das Soll schon
    überschritten. Ein laufender Auftrag unter dem Soll wäre sonst „Zeit
    gespart", obwohl noch Arbeit offen ist.
-->
<template>
    <div class="prp">
        <!-- Kennzahlen der Werkstatt -->
        <div class="prp__kpis">
            <div class="prp__kpi">
                <div class="prp__kpi-label">{{ t('PlannerView.report.capacity') }}</div>
                <div class="prp__kpi-value">{{ fmtDuration(total.capacity) }}</div>
                <div class="prp__muted">{{ t('PlannerView.unit.hours') }}</div>
            </div>
            <div class="prp__kpi">
                <div class="prp__kpi-label">{{ t('PlannerView.report.planned') }}</div>
                <div class="prp__kpi-value">{{ fmtDuration(total.planned) }}</div>
                <div class="prp__muted">{{ t('PlannerView.report.orders', { n: total.orders }) }}</div>
            </div>
            <div class="prp__kpi" :class="'prp__kpi--' + total.level">
                <div class="prp__kpi-label">{{ t('PlannerView.report.utilization') }}</div>
                <div class="prp__kpi-value">
                    {{ total.pct === null ? (total.over > 0 ? t('PlannerView.load.noCapacity') : '–') : total.pct + ' %' }}
                    <v-icon v-if="total.over > 0" size="small" color="error" :title="overHint(total, t)">mdi-alert-outline</v-icon>
                </div>
                <div class="prp__muted">{{ t('PlannerView.report.free', { time: fmtDuration(Math.max(0, total.capacity - total.planned)) }) }}</div>
            </div>
            <div class="prp__kpi">
                <div class="prp__kpi-label">{{ t('PlannerView.report.actual') }}</div>
                <div class="prp__kpi-value">{{ fmtDuration(total.actual) }}</div>
                <div class="prp__muted">{{ t('PlannerView.report.actualHint') }}</div>
            </div>
            <div class="prp__kpi" :class="deviationClass(total.deviation, total.compared)">
                <div class="prp__kpi-label">{{ t('PlannerView.report.deviation') }}</div>
                <div class="prp__kpi-value">{{ total.compared ? signed(total.deviation) : '–' }}</div>
                <div class="prp__muted">{{ total.compared ? t('PlannerView.compare.minutes', { n: signedMinutes(total.deviation) }) : t('PlannerView.compare.noActual') }}</div>
            </div>
        </div>

        <!-- je Mechaniker -->
        <section-card :title="t('PlannerView.report.byMechanic')" icon="mdi-account-wrench-outline" plain class="mb-4">
            <v-table density="compact">
                <thead>
                    <tr>
                        <th>{{ t('PlannerView.mechanic') }}</th>
                        <th class="text-right">{{ t('PlannerView.report.capacity') }}</th>
                        <th class="text-right">{{ t('PlannerView.report.planned') }}</th>
                        <th class="prp__load-col">{{ t('PlannerView.report.utilization') }}</th>
                        <th class="text-right">{{ t('PlannerView.report.actual') }}</th>
                        <th class="text-right">{{ t('PlannerView.report.deviation') }}</th>
                        <th class="text-right">{{ t('PlannerView.report.deviationMin') }}</th>
                    </tr>
                </thead>
                <tbody>
                    <tr v-for="m in byMechanic" :key="m.id">
                        <td class="font-weight-medium"><span class="prp__dot" :style="{ background: planner.colorOf(m.id) }" />{{ m.name }}</td>
                        <td class="text-right prp__num">{{ fmtDuration(m.capacity) }}</td>
                        <td class="text-right prp__num">{{ fmtDuration(m.planned) }}</td>
                        <td class="prp__load-col">
                            <planner-load :load="m" compact />
                        </td>
                        <td class="text-right prp__num">{{ m.actual ? fmtDuration(m.actual) : '–' }}</td>
                        <td class="text-right prp__num" :class="deviationClass(m.deviation, m.compared)">{{ m.compared ? signed(m.deviation) : '–' }}</td>
                        <td class="text-right prp__num" :class="deviationClass(m.deviation, m.compared)">{{ m.compared ? signedMinutes(m.deviation) : '–' }}</td>
                    </tr>
                    <tr v-if="!byMechanic.length">
                        <td colspan="7" class="text-center prp__muted py-4">{{ t('PlannerView.report.empty') }}</td>
                    </tr>
                </tbody>
            </v-table>
        </section-card>

        <!-- je Auftrag -->
        <section-card :title="t('PlannerView.report.byOrder')" icon="mdi-car-wrench" plain>
            <v-table density="compact">
                <thead>
                    <tr>
                        <th>{{ t('PlannerView.report.day') }}</th>
                        <th>{{ t('PlannerView.block.order') }}</th>
                        <th>{{ t('PlannerView.report.customerVehicle') }}</th>
                        <th>{{ t('PlannerView.mechanic') }}</th>
                        <th class="text-right" :title="t('PlannerView.report.targetHint')">{{ t('PlannerView.report.target') }}</th>
                        <th class="text-right">{{ t('PlannerView.report.actual') }}</th>
                        <th class="text-right">{{ t('PlannerView.report.deviation') }}</th>
                        <th class="text-right">{{ t('PlannerView.report.deviationMin') }}</th>
                        <th>{{ t('PlannerView.report.progress') }}</th>
                    </tr>
                </thead>
                <tbody>
                    <tr v-for="r in byOrder" :key="r.key" class="prp__row" @click="$emit('block-click', r.first)">
                        <td class="prp__num">{{ r.day }}</td>
                        <td class="font-weight-medium">{{ r.first.ordnumber }}</td>
                        <td>
                            {{ r.first.customer_name }}
                            <span class="prp__muted">{{ [r.first.kennzeichen, r.first.vehicle].filter(Boolean).join(' · ') }}</span>
                        </td>
                        <td><span class="prp__dot" :style="{ background: planner.colorOf(r.mechanicId) }" />{{ planner.employeeName(r.mechanicId) }}</td>
                        <td v-if="r.unplanned" class="text-right prp__muted" :title="t('PlannerView.report.unplannedHint')">{{ t('PlannerView.report.unplanned') }}</td>
                        <td v-else class="text-right prp__num">
                            {{ fmtDuration(r.target) }}
                            <div v-if="r.initial !== r.target" class="prp__muted" :title="t('PlannerView.report.initialHint')">
                                {{ r.initial > 0 ? t('PlannerView.report.initial', { time: fmtDuration(r.initial) }) : t('PlannerView.report.addedLater') }}
                            </div>
                            <div v-if="r.inRange !== r.target" class="prp__muted">{{ t('PlannerView.report.inRange', { time: fmtDuration(r.inRange) }) }}</div>
                        </td>
                        <td class="text-right prp__num">{{ r.actual ? fmtDuration(r.actual) : '–' }}</td>
                        <td v-if="r.running" colspan="2" class="text-right prp__muted" :title="t('PlannerView.report.runningHint')">{{ t('PlannerView.report.running') }}</td>
                        <template v-else>
                            <td class="text-right prp__num" :class="deviationClass(r.deviation, r.compared)">{{ r.compared ? signed(r.deviation) : '–' }}</td>
                            <td class="text-right prp__num" :class="deviationClass(r.deviation, r.compared)">{{ r.compared ? signedMinutes(r.deviation) : '–' }}</td>
                        </template>
                        <td>
                            <v-chip size="x-small" variant="tonal" :color="r.done ? 'success' : undefined">
                                {{ r.first.instructions_done }}/{{ r.first.instructions_total }}
                            </v-chip>
                        </td>
                    </tr>
                    <tr v-if="!byOrder.length">
                        <td colspan="9" class="text-center prp__muted py-4">{{ t('PlannerView.report.empty') }}</td>
                    </tr>
                </tbody>
            </v-table>
        </section-card>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import PlannerLoad from './planner-load.vue'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'
import { fmtDuration, splitTs, fromIso, utilization, utilizationLevel, overHint } from '@/features/lxcars/utils/plannerTime.js'

const props = defineProps({
    mechanics: { type: Array, required: true },   // [{ id, name }]
    dates: { type: Array, required: true },
})

defineEmits(['block-click'])

const { t, locale } = useI18n()
const planner = plannerStore()

function signed(min) {
    return (min > 0 ? '+' : '') + fmtDuration(min)
}
function signedMinutes(min) {
    return (min > 0 ? '+' : '') + min
}
function deviationClass(deviation, compared) {
    if (!compared || deviation === 0) return ''
    return deviation > 0 ? 'prp--over' : 'prp--under'
}

/**
 * Soll-Ist je Auftrag und Mechaniker. Eine Zeile entsteht für jeden Auftrag
 * mit einem Block im Zeitraum; Soll (target) und Ist gelten für den ganzen
 * Auftrag bei diesem Mechaniker, inRange ist der Anteil des Zeitraums.
 */
const byOrder = computed(() => {
    const ids = new Set(props.mechanics.map(m => m.id))
    const from = props.dates[0]
    const to = props.dates[props.dates.length - 1]
    const groups = new Map()
    for (const b of planner.blocks) {
        if (!ids.has(Number(b.mechanic_id))) continue
        const date = splitTs(b.dtstart).date
        if (date < from || date > to) continue
        const key = b.oe_id + '|' + b.mechanic_id
        let g = groups.get(key)
        if (!g) {
            g = {
                key, first: b, mechanicId: Number(b.mechanic_id), date, inRange: 0,
                target: Number(b.mechanic_scheduled) || 0,
                initial: Number(b.mechanic_initial) || 0,
                actual: Number(b.actual_minutes) || 0,
            }
            groups.set(key, g)
        }
        g.inRange += Number(b.minutes) || 0
        if (date < g.date) { g.date = date; g.first = b }
    }
    // Ist ohne Plan: Zeit eines Mechanikers an einem Auftrag, an dem er keinen Block (mehr) hat.
    // Die Zeile hängt am ersten Block des Auftrags im Zeitraum, gleich bei welchem Mechaniker.
    for (const u of planner.unplanned) {
        const mechanicId = Number(u.mechanic_id)
        if (!ids.has(mechanicId)) continue
        let first = null
        for (const b of planner.blocks) {
            if (Number(b.oe_id) !== Number(u.oe_id)) continue
            const date = splitTs(b.dtstart).date
            if (date < from || date > to) continue
            if (!first || String(b.dtstart) < String(first.dtstart)) first = b
        }
        if (!first) continue
        const key = u.oe_id + '|' + mechanicId + '|unplanned'
        groups.set(key, {
            key, first, mechanicId, date: splitTs(first.dtstart).date, inRange: 0,
            target: 0, initial: 0, actual: Number(u.actual_minutes) || 0, unplanned: true,
        })
    }
    return [...groups.values()]
        .map(g => {
            const done = g.first.instructions_total > 0 && g.first.instructions_done >= g.first.instructions_total
            // läuft noch und liegt unter dem Soll: die Abweichung steht noch nicht fest
            const running = !g.unplanned && g.actual > 0 && !done && g.actual <= g.target
            // „Ist ohne Plan" hat kein Soll und damit keine Abweichung
            return { ...g, done, running, compared: !g.unplanned && g.actual > 0 && !running }
        })
        .map(g => ({
            ...g,
            deviation: g.actual - g.target,
            day: fromIso(g.date).toLocaleDateString(locale.value, { weekday: 'short', day: '2-digit', month: '2-digit' }),
        }))
        .sort((a, b) => a.date.localeCompare(b.date) || String(a.first.ordnumber).localeCompare(String(b.first.ordnumber))
            || Number(!!a.unplanned) - Number(!!b.unplanned))
})

const byMechanic = computed(() => props.mechanics.map(m => {
    const load = planner.totals([m.id], props.dates)
    const rows = byOrder.value.filter(r => r.mechanicId === m.id)
    const actual = rows.reduce((s, r) => s + r.actual, 0)
    const withActual = rows.filter(r => r.compared)
    return {
        id: m.id,
        name: m.name,
        ...load,
        actual,
        compared: withActual.length > 0,
        deviation: withActual.reduce((s, r) => s + r.deviation, 0),
    }
}))

const total = computed(() => {
    const sum = (key) => byMechanic.value.reduce((s, m) => s + (m[key] || 0), 0)
    // Minuten summieren, Prozent einmal am Ende
    const planned = sum('planned')
    const capacity = sum('capacity')
    const over = sum('over')
    const pct = utilization(planned, capacity)
    return {
        planned, capacity, over, outside: sum('outside'), absent: sum('absent'), double: sum('double'),
        pct, level: utilizationLevel(pct, over),
        actual: sum('actual'),
        deviation: sum('deviation'),
        compared: byMechanic.value.some(m => m.compared),
        orders: new Set(byOrder.value.map(r => r.first.oe_id)).size,
    }
})
</script>

<style scoped>
.prp__kpis {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(160px, 1fr));
    gap: var(--oserp-gap);
    margin-bottom: var(--oserp-gap-lg);
}
.prp__kpi {
    padding: var(--oserp-gap);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    background: var(--oserp-surface);
}
.prp__kpi-label { font-size: 0.75rem; color: var(--oserp-text-muted); }
.prp__kpi-value { font-size: 1.6rem; font-weight: 600; font-variant-numeric: tabular-nums; line-height: 1.3; }
.prp__kpi--full .prp__kpi-value { color: rgb(var(--v-theme-warning)); }
.prp__kpi--over .prp__kpi-value,
.prp__kpi.prp--over .prp__kpi-value,
td.prp--over { color: rgb(var(--v-theme-error)); }
.prp__kpi.prp--under .prp__kpi-value,
td.prp--under { color: rgb(var(--v-theme-success)); }
.prp__muted { font-size: 0.76rem; color: var(--oserp-text-muted); }
.prp__num { font-variant-numeric: tabular-nums; white-space: nowrap; }
.prp__load-col { min-width: 150px; }
.prp__row { cursor: pointer; }
.prp__dot { display: inline-block; width: 10px; height: 10px; margin-right: 6px; border-radius: 50%; }
</style>
