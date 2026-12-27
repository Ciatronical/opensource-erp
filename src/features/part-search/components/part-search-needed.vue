<!-- src/features/part-search/components/part-search-needed.vue -->
<!-- „Gebraucht bis“: sofort, morgen oder in n Tagen. Daneben steht der Tag, der daraus wird (Wochenenden und Feiertage übersprungen), und die Menge, für die gerechnet wird. -->
<template>
    <div v-if="day" class="ps-needed" role="group" :aria-label="t('PartSearch.needed.label')">
        <span class="ps-needed__label">{{ t('PartSearch.needed.label') }}</span>
        <v-btn-toggle
            :model-value="mode" mandatory divided density="compact" variant="outlined" color="primary"
            @update:model-value="value => value && emit('update:mode', value)"
        >
            <v-btn value="now" size="small" class="text-none">{{ t('PartSearch.needed.now') }}</v-btn>
            <v-btn value="tomorrow" size="small" class="text-none">{{ t('PartSearch.needed.tomorrow') }}</v-btn>
            <v-btn value="days" size="small" class="text-none">{{ t('PartSearch.needed.days') }}</v-btn>
        </v-btn-toggle>
        <v-text-field
            v-if="mode === 'days'" v-model="daysText" type="number" min="1" :max="MAX_DAYS" step="1"
            :label="t('PartSearch.needed.daysField')" class="ps-needed__days" inputmode="numeric" autocomplete="off"
            @update:model-value="changeDays" @blur="daysText = String(days)"
        />
        <span class="ps-needed__day" :title="t('PartSearch.needed.hint')">
            <v-icon size="small">mdi-arrow-right</v-icon>
            {{ dayLabel(day, t, locale) }}
        </span>
        <v-text-field
            v-model="qtyText" type="number" min="1" :max="MAX_QTY" step="1"
            :label="t('PartSearch.needed.qty')" class="ps-needed__qty" inputmode="numeric" autocomplete="off"
            :title="t('PartSearch.needed.qtyHint')"
            @update:model-value="changeQty" @blur="qtyText = String(qty)"
        />
    </div>
</template>

<script setup>
import { ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { dayLabel } from '../composables/usePartSearchBasket.js'

// So weit reicht der Kalender der Datenbank (60 Tage); die Menge ist eine ganze Zahl bis 999
const MAX_DAYS = 60
const MAX_QTY = 999

const props = defineProps({
    mode: { type: String, required: true },
    days: { type: Number, default: 3 },
    qty: { type: Number, default: 1 },
    day: { type: String, default: null },
})
const emit = defineEmits(['update:mode', 'update:days', 'update:qty'])
const { t, locale } = useI18n()

// Die Felder zeigen, was getippt wird; gemeldet wird nur ein gültiger Wert, beim Verlassen steht wieder der gültige da
const daysText = ref(String(props.days))
const qtyText = ref(String(props.qty))
watch(() => props.days, value => { daysText.value = String(value) })
watch(() => props.qty, value => { qtyText.value = String(value) })

const whole = (value, max) => (/^\d+$/.test(String(value)) ? Math.min(max, Math.max(1, Number(value))) : null)
function changeDays(value) {
    const days = whole(value, MAX_DAYS)
    if (days !== null) emit('update:days', days)
}
function changeQty(value) {
    const qty = whole(value, MAX_QTY)
    if (qty !== null) emit('update:qty', qty)
}
</script>

<style scoped>
.ps-needed {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap);
    margin-top: var(--oserp-gap);
}

.ps-needed__label {
    font-weight: var(--oserp-section-title-weight);
}

.ps-needed__days,
.ps-needed__qty {
    max-width: 7rem;
}

.ps-needed__day {
    display: inline-flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-primary-soft);
    font-weight: var(--oserp-section-title-weight);
}
</style>
