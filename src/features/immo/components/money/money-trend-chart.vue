<!-- src/features/immo/components/money/money-trend-chart.vue -->
<!--
    Monatsverlauf des Ergebnisses als Balken (SVG, ohne Zusatzbibliothek) mit gestricheltem Soll-Strich, falls vorhanden.
    Props: months [{ month: 'JJJJ-MM-01', profit, soll? }]
-->
<template>
    <svg class="immo-money-trend" :viewBox="`0 0 ${W} ${H}`" role="img" :aria-label="t('immo.money.profit.trend')" preserveAspectRatio="xMidYMid meet">
        <line :x1="PAD" :x2="W - PAD" :y1="zero_y" :y2="zero_y" class="immo-money-trend__axis" />
        <g v-for="(m, i) in bars" :key="m.month">
            <rect :x="m.x" :y="m.y" :width="m.w" :height="m.h" class="immo-money-trend__bar" :class="m.value < 0 ? 'immo-money-trend__bar--neg' : 'immo-money-trend__bar--pos'" rx="2">
                <title>{{ m.label }}: {{ formatMoney(m.value) }}</title>
            </rect>
            <line v-if="m.soll_y !== null" :x1="m.x" :x2="m.x + m.w" :y1="m.soll_y" :y2="m.soll_y" class="immo-money-trend__soll" />
            <text :x="m.x + m.w / 2" :y="H - 6" class="immo-money-trend__label" text-anchor="middle">{{ m.short }}</text>
            <text v-if="i === peak" :x="m.x + m.w / 2" :y="Math.max(12, m.y - 4)" class="immo-money-trend__value" text-anchor="middle">{{ formatMoney(m.value) }}</text>
        </g>
    </svg>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import i18n from '@/i18n/index.js'
import { formatMoney } from '../../composables/useImmoFormat.js'

const props = defineProps({ months: { type: Array, default: () => [] } })
const { t } = useI18n()
const W = 720
const H = 200
const PAD = 8
const BASE = 22

const locale = () => { const l = i18n.global.locale; return (typeof l === 'string' ? l : l?.value) || 'de' }
const scale = computed(() => {
    const vals = props.months.flatMap(m => [Number(m.profit || 0), m.soll === undefined || m.soll === null ? 0 : Number(m.soll)])
    const max = Math.max(0, ...vals)
    const min = Math.min(0, ...vals)
    return { max, min, span: max - min || 1 }
})
const area = H - BASE - 16
const y_of = (v) => 16 + ((scale.value.max - v) / scale.value.span) * area
const zero_y = computed(() => y_of(0))
const peak = computed(() => {
    let best = -1
    let bv = -Infinity
    props.months.forEach((m, i) => { if (Math.abs(Number(m.profit || 0)) > bv) { bv = Math.abs(Number(m.profit || 0)); best = i } })
    return best
})
const bars = computed(() => {
    const n = props.months.length || 1
    const step = (W - 2 * PAD) / n
    return props.months.map((m, i) => {
        const v = Number(m.profit || 0)
        const y1 = y_of(v)
        const d = new Date(m.month + 'T00:00:00')
        return {
            month: m.month, value: v, x: PAD + i * step + step * 0.15, w: step * 0.7,
            y: Math.min(y1, zero_y.value), h: Math.max(Math.abs(y1 - zero_y.value), 1),
            soll_y: m.soll === undefined || m.soll === null ? null : y_of(Number(m.soll)),
            label: new Intl.DateTimeFormat(locale(), { month: 'long', year: 'numeric' }).format(d),
            short: new Intl.DateTimeFormat(locale(), { month: 'short' }).format(d),
        }
    })
})
</script>

<style scoped>
.immo-money-trend { width: 100%; height: auto; max-height: 240px; }
.immo-money-trend__axis { stroke: var(--oserp-border); stroke-width: 1; }
.immo-money-trend__bar--pos { fill: rgb(var(--v-theme-success)); }
.immo-money-trend__bar--neg { fill: rgb(var(--v-theme-error)); }
.immo-money-trend__soll { stroke: var(--oserp-primary); stroke-width: 2; stroke-dasharray: 4 3; }
.immo-money-trend__label { font-size: 11px; fill: var(--oserp-text-muted); }
.immo-money-trend__value { font-size: 11px; fill: currentColor; }
</style>
