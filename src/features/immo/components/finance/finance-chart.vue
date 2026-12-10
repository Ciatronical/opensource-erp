<!-- src/features/immo/components/finance/finance-chart.vue -->
<!-- Linienkurve (SVG, ohne Zusatzpaket): points = [{ x: Datum/Zahl, y: Zahl }]; zweite Reihe optional -->
<template>
    <div class="u4-chartbox" role="img" :aria-label="label">
        <svg class="u4-chart" :viewBox="`0 0 ${W} ${H}`" preserveAspectRatio="none" aria-hidden="true">
            <line v-for="g in grid" :key="g.y" :x1="PAD_L" :x2="W - PAD_R" :y1="g.py" :y2="g.py" />
            <path v-if="area" :d="area" class="u4-area" />
            <path v-for="(s, i) in paths" :key="i" :d="s" class="u4-line" :class="{ 'u4-line--b': i === 1 }" />
        </svg>
        <!-- Beschriftungen als normaler Text: in der gestreckten Grafik würde die Schrift verzerrt und am Rand abgeschnitten -->
        <span v-for="g in grid" :key="`t${g.y}`" class="u4-chartbox__y" :style="{ top: `${(g.py / H) * 100}%` }">{{ short(g.y) }}</span>
        <span v-for="(tk, n) in xticks" :key="tk.i" class="u4-chartbox__x" :class="{ 'u4-chartbox__x--first': n === 0, 'u4-chartbox__x--last': n === xticks.length - 1 }" :style="{ left: `${(tk.px / W) * 100}%` }">{{ tk.text }}</span>
    </div>
</template>

<script setup>
import { computed } from 'vue'

const props = defineProps({
    series: { type: Array, default: () => [] },   // [{ points: [{ x, y }] }]
    label: { type: String, default: '' },
    xformat: { type: Function, default: v => String(v).slice(0, 4) },
})
const W = 600, H = 190, PAD_L = 44, PAD_R = 8, PAD_T = 8, PAD_B = 20

const all = computed(() => props.series.flatMap(s => s.points))
const xs = computed(() => all.value.map(p => new Date(String(p.x).length <= 10 ? p.x + 'T00:00:00' : p.x).getTime() || Number(p.x)))
const x_min = computed(() => Math.min(...xs.value))
const x_max = computed(() => Math.max(...xs.value))
const y_max = computed(() => Math.max(1, ...all.value.map(p => Number(p.y) || 0)))
const sx = x => PAD_L + ((x - x_min.value) / ((x_max.value - x_min.value) || 1)) * (W - PAD_L - PAD_R)
const sy = y => H - PAD_B - (y / y_max.value) * (H - PAD_T - PAD_B)
const toXs = s => s.points.map(p => sx(new Date(String(p.x).length <= 10 ? p.x + 'T00:00:00' : p.x).getTime() || Number(p.x)))
const paths = computed(() => props.series.filter(s => s.points.length).map(s => {
    const px = toXs(s)
    return s.points.map((p, i) => `${i ? 'L' : 'M'}${px[i].toFixed(1)},${sy(Number(p.y) || 0).toFixed(1)}`).join(' ')
}))
const area = computed(() => {
    const s = props.series[0]
    if (!s || !s.points.length) return ''
    const px = toXs(s)
    return `${paths.value[0]} L${px[px.length - 1].toFixed(1)},${sy(0)} L${px[0].toFixed(1)},${sy(0)} Z`
})
const grid = computed(() => [0, 0.5, 1].map(f => ({ y: y_max.value * f, py: sy(y_max.value * f) })))
const xticks = computed(() => {
    const pts = props.series[0]?.points || []
    if (pts.length < 2) return []
    const n = Math.min(5, pts.length)
    return Array.from({ length: n }, (_, k) => {
        const i = Math.round((k * (pts.length - 1)) / (n - 1))
        return { i, px: toXs(props.series[0])[i], text: props.xformat(pts[i].x) }
    })
})
const short = v => (v >= 1000 ? `${Math.round(v / 1000)}k` : String(Math.round(v)))
</script>

<style scoped>
.u4-chartbox { position: relative; width: 100%; height: 12rem; }
.u4-chartbox .u4-chart { position: absolute; inset: 0; width: 100%; height: 100%; }
.u4-chartbox__y, .u4-chartbox__x { position: absolute; font-size: 0.7rem; line-height: 1; color: var(--oserp-text-muted); white-space: nowrap; }
.u4-chartbox__y { left: 0; transform: translateY(-50%); }
.u4-chartbox__x { bottom: 0; transform: translateX(-50%); }
.u4-chartbox__x--first { transform: translateX(0); }
.u4-chartbox__x--last { transform: translateX(-100%); }
</style>
