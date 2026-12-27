<!-- src/features/part-search/components/part-search-stock.vue -->
<!-- Verfügbarkeit eines Angebots: Farbe, Menge und Wortlaut des Lieferanten -->
<template>
    <span class="ps-stock">
        <v-icon size="x-small" :color="color">{{ offer.available === null ? 'mdi-help-circle-outline' : 'mdi-circle' }}</v-icon>
        {{ text }}
    </span>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'

const props = defineProps({ offer: { type: Object, required: true }, qty: { type: Number, default: 1 } })
const { t } = useI18n()

const color = computed(() => ({ true: 'success', false: 'error' })[String(props.offer.available)] || 'grey')
const text = computed(() => {
    const { available, stock, availability, delivery, ownPart } = props.offer
    // Eigener Bestand, der für die Menge nicht reicht
    if (ownPart && available && Number(stock) < props.qty) return t('PartSearch.stock.only', { count: stock })
    const state = available && stock ? t('PartSearch.stock.count', { count: stock })
        : availability || t(`PartSearch.stock.${available === null ? 'unknown' : (available ? 'yes' : 'no')}`)
    return [state, delivery].filter(Boolean).join(', ')
})
</script>

<style scoped>
.ps-stock {
    display: inline-flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}
</style>
