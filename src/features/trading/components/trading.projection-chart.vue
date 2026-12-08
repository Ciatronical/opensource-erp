<!-- src/features/trading/components/trading.projection-chart.vue -->
<!--
    Hochrechnung des Kapitals: bisheriger Verlauf (durchgezogen) und die
    Fortschreibung mit dem bisherigen Zuwachs (gestrichelt) auf EINER Zeitachse
    in der Kontowährung. Die Zeitachse ist maßstäblich (Tage), die Striche
    stehen an den Monatsanfängen. Die Zahlen kommen fertig vom Server
    (TradingReport::projection) — hier wird nur gezeichnet.
-->
<template>
    <div class="trading-chart" :style="{ height: height + 'px' }">
        <Line v-if="hasData" :data="chartData" :options="chartOptions" />
        <div v-else class="trading-chart__empty">{{ emptyText }}</div>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { Line } from 'vue-chartjs'
import { Chart as ChartJS, LineElement, PointElement, LinearScale, Tooltip, Legend } from 'chart.js'
import { useTheme } from 'vuetify'
import { useI18n } from 'vue-i18n'

ChartJS.register(LineElement, PointElement, LinearScale, Tooltip, Legend)

const props = defineProps({
    // Beide: [{ x: 'JJJJ-MM-TT', y: Kontowert }]
    history: { type: Array, default: () => [] },
    projection: { type: Array, default: () => [] },
    historyLabel: { type: String, default: '' },
    projectionLabel: { type: String, default: '' },
    currency: { type: String, default: 'EUR' },
    height: { type: Number, default: 300 },
    emptyText: { type: String, default: '' },
})
const theme = useTheme()
const { locale } = useI18n()

// Dieselbe Palette wie trading.line-chart.vue: Farbe hängt an der Stelle der Reihe
const dark = computed(() => theme.global.current.value.dark)
const C = computed(() => dark.value
    ? { lines: ['#3987e5', '#d95926'], grid: 'rgba(255,255,255,0.08)', text: '#c3c2b7' }
    : { lines: ['#2a78d6', '#eb6834'], grid: 'rgba(0,0,0,0.07)', text: '#52514e' })

// Tage als Zeitstempel (UTC), damit die Achse maßstäblich ist
function toPoints(list) {
    return list
        .map(p => ({ x: Date.parse(String(p.x).slice(0, 10) + 'T00:00:00Z'), y: Number(p.y) }))
        .filter(p => Number.isFinite(p.x) && Number.isFinite(p.y))
        .sort((a, b) => a.x - b.x)
}
const historyPoints = computed(() => toPoints(props.history))
const projectionPoints = computed(() => toPoints(props.projection))
const hasData = computed(() => projectionPoints.value.length > 1)

const fmtMoney = v => new Intl.NumberFormat(locale.value, { style: 'currency', currency: props.currency, maximumFractionDigits: 0 }).format(v)
const fmtDay = ms => new Intl.DateTimeFormat(locale.value, { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'UTC' }).format(new Date(ms))
const fmtMonth = ms => new Intl.DateTimeFormat(locale.value, { month: 'short', year: '2-digit', timeZone: 'UTC' }).format(new Date(ms))

// Achsenstriche an den Monatsanfängen
function monthTicks(min, max) {
    const ticks = []
    const d = new Date(min)
    let t = Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + (d.getUTCDate() > 1 ? 1 : 0), 1)
    while (t <= max) {
        ticks.push({ value: t })
        const m = new Date(t)
        t = Date.UTC(m.getUTCFullYear(), m.getUTCMonth() + 1, 1)
    }
    return ticks
}

const chartData = computed(() => ({
    datasets: [
        {
            label: props.historyLabel,
            data: historyPoints.value,
            borderColor: C.value.lines[0], backgroundColor: C.value.lines[0],
            borderWidth: 2, pointRadius: 0, pointHoverRadius: 5, tension: 0.15,
        },
        {
            label: props.projectionLabel,
            data: projectionPoints.value,
            borderColor: C.value.lines[1], backgroundColor: C.value.lines[1],
            borderWidth: 2, borderDash: [7, 5], pointRadius: 0, pointHoverRadius: 5, tension: 0,
        },
    ],
}))

const chartOptions = computed(() => {
    const all = [...historyPoints.value, ...projectionPoints.value]
    const min = Math.min(...all.map(p => p.x))
    const max = Math.max(...all.map(p => p.x))
    return {
        responsive: true,
        maintainAspectRatio: false,
        interaction: { mode: 'nearest', axis: 'x', intersect: false },
        plugins: {
            legend: {
                position: 'top', align: 'end',
                labels: { color: C.value.text, usePointStyle: true, pointStyle: 'line', boxWidth: 24, padding: 16 },
            },
            tooltip: {
                callbacks: {
                    title: (items) => fmtDay(items[0].parsed.x),
                    label: (ctx) => ` ${ctx.dataset.label}: ${fmtMoney(ctx.parsed.y)}`,
                },
            },
        },
        scales: {
            x: {
                type: 'linear', min, max,
                grid: { display: false },
                afterBuildTicks(axis) { axis.ticks = monthTicks(min, max) },
                ticks: { color: C.value.text, maxRotation: 0, autoSkipPadding: 16, callback: (v) => fmtMonth(v) },
            },
            y: { grid: { color: C.value.grid }, border: { display: false }, ticks: { color: C.value.text, callback: (v) => fmtMoney(v) } },
        },
    }
})
</script>

<style scoped>
.trading-chart { position: relative; }
.trading-chart__empty {
    height: 100%;
    display: flex;
    align-items: center;
    justify-content: center;
    color: var(--oserp-text-muted);
    text-align: center;
    padding: var(--oserp-gap-lg);
}
</style>
