<!-- src/features/immo/components/meters/immo-reading-chart.vue -->
<!--
    Verlaufskurve der Zählerstände (SVG, ohne Zusatzpaket). Fallende Stände und Schätzungen sind markiert; die Punkte
    sind Schaltflächen (Tastatur) und nennen Datum und Stand.

    Props: points [{ id, date, value, estimated }], unit (Kurzzeichen)
-->
<template>
    <figure class="rc">
        <svg v-if="series.length >= 2" :viewBox="`0 0 ${W} ${H}`" role="img" :aria-label="t('immo.meters.chart.label')" class="rc__svg" preserveAspectRatio="xMidYMid meet">
            <g class="rc__grid">
                <line v-for="g in grid" :key="g.y" :x1="PAD_L" :x2="W - PAD_R" :y1="g.y" :y2="g.y" />
                <text v-for="g in grid" :key="'t' + g.y" :x="PAD_L - 6" :y="g.y + 4" text-anchor="end">{{ g.label }}</text>
                <text v-for="x in x_ticks" :key="'x' + x.x" :x="x.x" :y="H - 6" text-anchor="middle">{{ x.label }}</text>
            </g>
            <polyline :points="line" class="rc__line" />
            <g v-for="p in dots" :key="p.id" class="rc__dot" :class="{ 'rc__dot--bad': p.falling, 'rc__dot--est': p.estimated }" tabindex="0" role="img" :aria-label="p.text">
                <circle :cx="p.x" :cy="p.y" r="5" />
                <title>{{ p.text }}</title>
            </g>
        </svg>
        <p v-else class="rc__empty">{{ t('immo.meters.chart.empty') }}</p>
        <figcaption v-if="series.length >= 2" class="rc__legend">
            <span><i class="rc__key rc__key--line" /> {{ t('immo.meters.chart.readings', { unit }) }}</span>
            <span><i class="rc__key rc__key--est" /> {{ t('immo.meters.chart.estimated') }}</span>
            <span><i class="rc__key rc__key--bad" /> {{ t('immo.meters.chart.falling') }}</span>
        </figcaption>
    </figure>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'

const props = defineProps({ points: { type: Array, default: () => [] }, unit: { type: String, default: '' } })
const { t } = useI18n()
const W = 640, H = 220, PAD_L = 64, PAD_R = 16, PAD_T = 14, PAD_B = 26

const series = computed(() => [...props.points].filter(p => p.value !== null && p.value !== undefined).sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0)))
const time = (d) => new Date(d + 'T00:00:00').getTime()
const bounds = computed(() => {
    const s = series.value
    const vals = s.map(p => Number(p.value))
    let min = Math.min(...vals), max = Math.max(...vals)
    if (min === max) { min -= 1; max += 1 }
    return { t0: time(s[0].date), t1: time(s[s.length - 1].date) || 1, min, max }
})
const sx = (d) => { const b = bounds.value; return PAD_L + (b.t1 === b.t0 ? 0.5 : (time(d) - b.t0) / (b.t1 - b.t0)) * (W - PAD_L - PAD_R) }
const sy = (v) => { const b = bounds.value; return H - PAD_B - ((Number(v) - b.min) / (b.max - b.min)) * (H - PAD_T - PAD_B) }
const dots = computed(() => series.value.map((p, i, a) => ({
    ...p, x: sx(p.date), y: sy(p.value), falling: i > 0 && Number(p.value) < Number(a[i - 1].value),
    text: `${formatDate(p.date)}: ${formatNumber(p.value, 4)} ${props.unit}`,
})))
const line = computed(() => dots.value.map(p => `${p.x.toFixed(1)},${p.y.toFixed(1)}`).join(' '))
const grid = computed(() => {
    const b = bounds.value
    return [0, 0.5, 1].map(f => ({ y: sy(b.min + (b.max - b.min) * f), label: formatNumber(b.min + (b.max - b.min) * f, 0) }))
})
const x_ticks = computed(() => {
    const s = series.value
    const picks = [s[0], s[Math.floor((s.length - 1) / 2)], s[s.length - 1]].filter((p, i, a) => a.findIndex(q => q.date === p.date) === i)
    const ticks = picks.map(p => ({ x: sx(p.date), label: formatDate(p.date) }))
    // Beschriftungen, die sich überlappen würden (zwei Termine kurz hintereinander), weglassen: Anfang und Ende bleiben, die Mitte weicht
    const MIN_GAP = 96
    const out = []
    ticks.forEach((tk, i) => {
        const last = out[out.length - 1]
        if (last && tk.x - last.x < MIN_GAP) { if (i === ticks.length - 1 && out.length > 1) { out.pop(); out.push(tk) } return }
        out.push(tk)
    })
    return out
})
</script>

<style scoped>
.rc { margin: 0; }
.rc__svg { width: 100%; height: auto; max-height: 16rem; display: block; }
.rc__grid line { stroke: var(--oserp-border); stroke-width: 1; }
.rc__grid text { fill: var(--oserp-text-muted); font-size: 11px; }
.rc__line { fill: none; stroke: var(--oserp-primary); stroke-width: 2; }
.rc__dot circle { fill: var(--oserp-surface); stroke: var(--oserp-primary); stroke-width: 2; }
.rc__dot--est circle { stroke-dasharray: 3 2; }
.rc__dot--bad circle { stroke: rgb(var(--v-theme-error)); fill: rgb(var(--v-theme-error)); }
.rc__dot:focus-visible circle { stroke-width: 4; }
.rc__empty { color: var(--oserp-text-muted); padding: var(--oserp-gap); }
.rc__legend { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); color: var(--oserp-text-muted); font-size: 0.8rem; }
.rc__key { display: inline-block; width: 10px; height: 10px; border-radius: 50%; border: 2px solid var(--oserp-primary); margin-right: var(--oserp-gap-xs); }
.rc__key--line { background: var(--oserp-surface); }
.rc__key--est { border-style: dashed; }
.rc__key--bad { border-color: rgb(var(--v-theme-error)); background: rgb(var(--v-theme-error)); }
</style>
