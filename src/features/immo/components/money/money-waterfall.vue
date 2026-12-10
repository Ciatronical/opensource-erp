<!-- src/features/immo/components/money/money-waterfall.vue -->
<!--
    Wasserfall des Ergebnisses als waagerechte Balken (auch auf dem Handy lesbar): Einnahmen bauen auf, Ausgaben mindern,
    am Ende steht das Ergebnis. Reine CSS-Darstellung, keine Zusatzbibliothek.
    Props: lines [{ category_code, name, amount, direction, in_profit }], result
-->
<template>
    <div class="immo-money-wf" role="img" :aria-label="t('immo.money.profit.waterfall')">
        <div v-for="b in bars" :key="b.key" class="immo-money-wf__row">
            <button type="button" class="immo-money-wf__label" :title="b.name" :disabled="!b.category_code" @click="b.category_code && $emit('drill', b.category_code)">{{ b.name }}</button>
            <div class="immo-money-wf__track">
                <span class="immo-money-wf__zero" :style="{ left: zero + '%' }" />
                <span class="immo-money-wf__bar" :class="`immo-money-wf__bar--${b.kind}`" :style="{ left: b.left + '%', width: b.width + '%' }" />
            </div>
            <div class="immo-money-wf__value"><money-amount :value="b.value" :signed="b.kind === 'result'" /></div>
        </div>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import MoneyAmount from './money-amount.vue'

const props = defineProps({ lines: { type: Array, default: () => [] }, result: { type: Number, default: 0 } })
defineEmits(['drill'])
const { t } = useI18n()

const steps = computed(() => {
    let cum = 0
    const out = []
    for (const l of props.lines.filter(x => x.in_profit && Number(x.amount) !== 0).sort((a, b) => (a.direction === b.direction ? 0 : a.direction === 'income' ? -1 : 1))) {
        const amount = Number(l.amount)
        const start = cum
        cum += l.direction === 'expense' ? -amount : amount
        out.push({ key: l.category_code, category_code: l.category_code, name: l.name, kind: l.direction === 'expense' ? 'expense' : 'income', start, end: cum, value: l.direction === 'expense' ? -amount : amount })
    }
    out.push({ key: '_result', category_code: '', name: t('immo.money.profit.result'), kind: 'result', start: 0, end: props.result, value: props.result })
    return out
})
const range = computed(() => {
    const vals = [0, ...steps.value.flatMap(s => [s.start, s.end])]
    const min = Math.min(...vals)
    const max = Math.max(...vals)
    return { min, span: max - min || 1 }
})
const pct = (v) => ((v - range.value.min) / range.value.span) * 100
const zero = computed(() => pct(0))
const bars = computed(() => steps.value.map(s => {
    const a = pct(Math.min(s.start, s.end))
    const b = pct(Math.max(s.start, s.end))
    return { ...s, left: a, width: Math.max(b - a, 0.6) }
}))
</script>

<style scoped>
.immo-money-wf { display: flex; flex-direction: column; gap: var(--oserp-gap-xs); }
.immo-money-wf__row { display: grid; grid-template-columns: minmax(110px, 34%) 1fr minmax(84px, auto); align-items: center; gap: var(--oserp-gap); min-height: 28px; }
.immo-money-wf__label { all: unset; box-sizing: border-box; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 0.875rem; cursor: pointer; }
.immo-money-wf__label:disabled { cursor: default; }
.immo-money-wf__label:not(:disabled):hover, .immo-money-wf__label:focus-visible { text-decoration: underline; }
.immo-money-wf__track { position: relative; height: 18px; background: var(--oserp-surface-soft); border-radius: var(--oserp-radius-sm); }
.immo-money-wf__zero { position: absolute; top: 0; bottom: 0; width: 1px; background: var(--oserp-border); }
.immo-money-wf__bar { position: absolute; top: 2px; bottom: 2px; border-radius: 3px; }
.immo-money-wf__bar--income { background: rgb(var(--v-theme-success)); }
.immo-money-wf__bar--expense { background: rgb(var(--v-theme-error)); }
.immo-money-wf__bar--result { background: var(--oserp-primary); }
.immo-money-wf__value { text-align: right; font-size: 0.875rem; }
</style>
