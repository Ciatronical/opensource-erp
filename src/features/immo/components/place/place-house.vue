<!-- src/features/immo/components/place/place-house.vue -->
<!--
    Was zum ganzen Haus gehört (nicht zu einer einzelnen Wohnung): der Steckbrief („Über dieses Haus“), Zähler des Hauses, Mülltonnen für alle, die Nebenkostenabrechnung.
    Props: building { id, short }, meters, bins   Events: changed
-->
<template>
    <div class="ph">
        <p class="ph__hint"><v-icon icon="mdi-gesture-tap" size="22" /> {{ t('immo.place.tap_hint') }}</p>
        <place-profile :building_id="building.id" />
        <place-card icon="mdi-counter" :title="t('immo.place.house_meters')" :count="meters.length">
            <place-meters :meters="meters" @changed="emit('changed')" />
        </place-card>
        <place-card icon="mdi-trash-can-outline" :title="t('immo.place.house_bins')" :count="bins.length">
            <place-bins :bins="bins" :building_id="building.id" @changed="emit('changed')" />
        </place-card>
        <place-card v-if="can_settle" icon="mdi-calculator-variant-outline" :title="t('immo.place.settlements')">
            <object-settlements :building_id="building.id" />
        </place-card>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import PlaceCard from './place-card.vue'
import PlaceProfile from './place-profile.vue'
import PlaceMeters from './place-meters.vue'
import PlaceBins from './place-bins.vue'
import ObjectSettlements from '../object/object-settlements.vue'

defineProps({ building: { type: Object, required: true }, meters: { type: Array, default: () => [] }, bins: { type: Array, default: () => [] } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const router = useRouter()
const store = immoStore()
const can_settle = computed(() => router.hasRoute('immo-billing') && store.can('settlement.read'))
</script>

<style scoped>
.ph__hint { display: flex; align-items: center; gap: var(--oserp-gap-sm); margin: 0 0 var(--oserp-gap-lg); padding: var(--oserp-gap) var(--oserp-gap-lg); border-radius: 14px; background: var(--oserp-primary-soft); color: var(--oserp-primary-strong); font-weight: 600; }
</style>
