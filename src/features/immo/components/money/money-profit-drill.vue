<!-- src/features/immo/components/money/money-profit-drill.vue -->
<!--
    Drilldown einer Ergebniszeile bis zur Buchung: zeigt die Zahlungszuordnungen, manuellen Posten und Belegbuchungen,
    aus denen die Zahl besteht, mit Herkunft. Jede Zeile führt zum Datensatz.
-->
<template>
    <v-dialog :model-value="modelValue" max-width="1000" scrollable :fullscreen="display.smAndDown.value" @update:model-value="$emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ title }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="$emit('update:modelValue', false)" /></v-card-title>
            <v-card-subtitle>{{ t('immo.money.profit.drill_hint') }}</v-card-subtitle>
            <v-card-text>
                <v-tabs v-model="tab" density="compact">
                    <v-tab v-for="s in sources" :key="s.entity" :value="s.entity">{{ t(`immo.money.profit.source.${s.key}`) }}</v-tab>
                </v-tabs>
                <v-window v-model="tab" class="mt-3">
                    <v-window-item v-for="s in sources" :key="s.entity" :value="s.entity">
                        <p class="immo-money-drill__origin">{{ t(`immo.money.profit.source_hint.${s.key}`) }}</p>
                        <immo-entity-list v-if="tab === s.entity" :entity="s.entity" :base_filter="s.filter" embedded :navigate="true" />
                    </v-window-item>
                </v-window>
            </v-card-text>
            <v-card-actions><v-spacer /><v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('immo.close') }}</v-btn></v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useDisplay } from 'vuetify'
import ImmoEntityList from '../immo-entity-list.vue'

const props = defineProps({
    modelValue: Boolean,
    category_code: { type: String, default: '' },
    title: { type: String, default: '' },
    owner_id: { type: Number, default: null },
    building_id: { type: Number, default: null },
    year: { type: Number, default: null },
})
defineEmits(['update:modelValue'])
const { t } = useI18n()
const display = useDisplay()
const tab = ref('payment_allocations_immo')
const sources = computed(() => {
    const own = [{ column: 'category_code', op: 'eq', value: props.category_code }, ...(props.owner_id ? [{ column: 'owner_id', op: 'eq', value: props.owner_id }] : []), ...(props.building_id ? [{ column: 'building_id', op: 'eq', value: props.building_id }] : [])]
    return [
        { key: 'payments', entity: 'payment_allocations_immo', filter: [{ column: 'pl_category_code', op: 'eq', value: props.category_code }, ...(props.year ? [{ column: 'tax_year', op: 'eq', value: props.year }] : [])] },
        { key: 'entries', entity: 'pl_entries_immo', filter: own },
        { key: 'bookings', entity: 'pl_bookings_immo', filter: own },
    ]
})
watch(() => props.category_code, () => { tab.value = 'payment_allocations_immo' })
</script>

<style scoped>
.immo-money-drill__origin { margin: 0 0 var(--oserp-gap); font-size: 0.875rem; color: var(--oserp-text-muted); }
</style>
