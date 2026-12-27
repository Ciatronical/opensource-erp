<!-- src/features/part-search/components/part-search-arrival.vue -->
<!-- Ankunft eines Angebots für die gesuchte Menge: groß der Tag (oder „nur n Stück“, wenn die bekannte Menge kleiner ist als die gewünschte), darunter die Staffeln; „zu spät“, wenn der Tag nach „gebraucht bis“ liegt; „–“: Ankunft unbekannt -->
<template>
    <div class="ps-arrival">
        <span v-if="offer.ownPart && offer.available && Number(offer.stock) >= qty" class="ps-arrival__main ps-arrival--ok">{{ t('PartSearch.arrival.now') }}</span>
        <div v-else-if="info.short" class="ps-arrival__main ps-arrival--late">
            {{ t('PartSearch.arrival.only', { count: info.stock }) }}
        </div>
        <template v-else-if="info.arrival">
            <div class="ps-arrival__main" :class="late ? 'ps-arrival--late' : 'ps-arrival--ok'">{{ dayLabel(info.arrival, t, locale) }}</div>
            <div v-if="late" class="ps-arrival--late ps-arrival__small" :title="t('PartSearch.arrival.lateHint', { day: dayLabel(needed, t, locale) })">{{ t('PartSearch.arrival.late') }}</div>
        </template>
        <span v-else class="ps-arrival__unknown" :title="t('PartSearch.arrival.unknownHint')">–</span>
        <div v-if="tierText" class="ps-arrival__small">{{ tierText }}</div>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { dayLabel, offerArrival } from '../composables/usePartSearchBasket.js'

const props = defineProps({
    offer: { type: Object, required: true },
    needed: { type: String, default: null },
    qty: { type: Number, default: 1 },
})
const { t, locale } = useI18n()

// Ankunft für die gewünschte Menge; short: die bekannte lieferbare Menge ist kleiner (dann steht „nur n Stück“, kein Tag)
const info = computed(() => offerArrival(props.offer, props.qty))
const late = computed(() => !!(props.needed && info.value.arrival && info.value.arrival > props.needed))
const tiers = computed(() => (props.offer.tiers || []).filter(tier => tier.arrival))
const amount = tier => `${tier.qty}${tier.more ? '+' : ''}`
// Die Staffelzeile nur, wenn sie mehr sagt als die große Zeile: bei einer Staffel die Menge, bei mehreren Menge und Tag
const tierText = computed(() => {
    if (tiers.value.length === 1) return tiers.value[0].qty && !info.value.short ? t('PartSearch.arrival.qtyOnly', { qty: amount(tiers.value[0]) }) : ''
    if (tiers.value.length < 2) return ''
    return tiers.value.map(tier => {
        const day = dayLabel(tier.arrival, t, locale.value)
        return tier.qty ? t('PartSearch.arrival.tier', { qty: amount(tier), day }) : day
    }).join(' · ')
})
</script>

<style scoped>
.ps-arrival__main {
    font-weight: var(--oserp-section-title-weight);
}

.ps-arrival__small {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.ps-arrival--ok {
    color: rgb(var(--v-theme-success));
}

.ps-arrival--late {
    color: rgb(var(--v-theme-warning));
}

.ps-arrival__small.ps-arrival--late {
    font-weight: var(--oserp-section-title-weight);
}

.ps-arrival__unknown {
    color: var(--oserp-text-muted);
}
</style>
