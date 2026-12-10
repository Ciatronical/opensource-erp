<!-- src/features/immo/components/meters/immo-meter-consumption.vue -->
<!--
    Verbrauch je Jahr mit Vorjahresvergleich (Balken, Veränderung in Prozent), je Messstelle; auch für virtuelle Messstellen
    (Rest). Ein Aufruf mit allen Jahren (immoBatch von getPointConsumption).

    Props: point_id, unit (Kurzzeichen), years (Anzahl, Standard 5)
-->
<template>
    <div class="mc">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <table v-else class="mc__table">
            <caption class="mc__cap">{{ t('immo.meters.consumption.caption') }}</caption>
            <thead>
                <tr>
                    <th>{{ t('immo.meters.consumption.year') }}</th>
                    <th class="mc__bar-col">{{ t('immo.meters.consumption.quantity') }}</th>
                    <th class="mc__r">{{ t('immo.meters.consumption.change') }}</th>
                    <th><span class="mc__sr">{{ t('immo.meters.consumption.note') }}</span></th>
                </tr>
            </thead>
            <tbody>
                <tr v-for="r in rows" :key="r.year">
                    <th scope="row">{{ r.year }}</th>
                    <td class="mc__bar-col">
                        <template v-if="r.quantity !== null">
                            <div class="mc__bar" :style="{ width: r.width + '%' }" aria-hidden="true" />
                            <span class="mc__num">{{ formatNumber(r.quantity, 3) }} {{ unit }}</span>
                        </template>
                        <span v-else class="mc__muted">{{ t('immo.meters.consumption.none') }}</span>
                    </td>
                    <td class="mc__r mc__num">
                        <template v-if="r.change !== null"><v-icon :icon="r.change > 0 ? 'mdi-arrow-up' : r.change < 0 ? 'mdi-arrow-down' : 'mdi-minus'" size="x-small" /> {{ formatPercent(r.change) }}</template>
                    </td>
                    <td class="mc__note">
                        <v-chip v-if="r.running" size="x-small" variant="tonal">{{ t('immo.meters.consumption.running') }}</v-chip>
                        <v-chip v-if="r.estimated" size="x-small" variant="tonal" color="warning">{{ t('immo.meters.node.estimated') }}</v-chip>
                        <v-chip v-for="f in r.findings" :key="f" size="x-small" variant="tonal" color="warning">{{ findingText(f) }}</v-chip>
                    </td>
                </tr>
            </tbody>
        </table>
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatNumber, formatPercent } from '../../composables/useImmoFormat.js'
import { findingText, yearRanges } from './useMeters.js'

const props = defineProps({ point_id: { type: [Number, String], required: true }, unit: { type: String, default: '' }, years: { type: Number, default: 5 } })
const { t } = useI18n()
const store = immoStore()
const loading = ref(false)
const error = ref(null)
const raw = ref([])

const rows = computed(() => {
    const list = raw.value
    const max = Math.max(1, ...list.map(r => Number(r.quantity) || 0))
    return list.map((r, i) => {
        const prev = list[i + 1]
        // das laufende Jahr ist noch nicht vorbei: ein Vergleich mit dem vollen Vorjahr wäre irreführend
        const running = r.year === new Date().getFullYear()
        const change = !running && r.quantity !== null && prev && prev.quantity ? ((r.quantity - prev.quantity) / Math.abs(prev.quantity)) * 100 : null
        return { ...r, change, running, width: r.quantity === null ? 0 : Math.max(2, (Math.abs(r.quantity) / max) * 100) }
    })
})

async function load() {
    loading.value = true; error.value = null
    try {
        const ranges = yearRanges(new Date().getFullYear(), props.years)
        const res = await store.immoBatch(ranges.map(y => ({ fn: 'getPointConsumption', payload: { meter_point_id: Number(props.point_id), from: y.from, to: y.to } })))
        raw.value = ranges.map((y, i) => {
            const c = res[i]?.consumption || {}
            return { year: y.year, quantity: c.quantity ?? null, estimated: !!c.is_estimated, findings: c.findings || [] }
        })
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => props.point_id, load, { immediate: true })
</script>

<style scoped>
.mc__table { width: 100%; border-collapse: collapse; }
.mc__cap { text-align: left; color: var(--oserp-text-muted); padding-bottom: var(--oserp-gap-sm); font-size: 0.85rem; }
.mc__table th, .mc__table td { padding: var(--oserp-gap-xs) var(--oserp-gap-sm); text-align: left; border-bottom: 1px solid var(--oserp-border-soft); }
.mc__r { text-align: right !important; }
.mc__bar-col { width: 55%; position: relative; }
.mc__bar { height: 1.3rem; background: var(--oserp-primary-soft); border-radius: var(--oserp-radius-sm); position: absolute; left: var(--oserp-gap-sm); top: 50%; transform: translateY(-50%); max-width: calc(100% - 2 * var(--oserp-gap-sm)); }
.mc__num { position: relative; font-variant-numeric: tabular-nums; padding-left: var(--oserp-gap-xs); }
.mc__muted { color: var(--oserp-text-muted); }
.mc__note { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); }
.mc__sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
</style>
