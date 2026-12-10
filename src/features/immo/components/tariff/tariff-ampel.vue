<!-- src/features/immo/components/tariff/tariff-ampel.vue -->
<!--
    Ampel eines Liefervertrags als Marke mit Symbol und Wort (nie nur Farbe). Die Farbe kommt aus der Datenbank
    (red, yellow, green, grey); der Text steht in immo.tariff.ampel.<farbe>.
    Props: ampel, compact
-->
<template>
    <v-chip :color="cfg.color" variant="tonal" :size="compact ? 'x-small' : 'small'" :prepend-icon="cfg.icon" :data-ampel="ampel || 'grey'">
        {{ t(`immo.tariff.ampel.${ampel || 'grey'}`) }}
    </v-chip>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { ampelOf } from './useTariff.js'

const props = defineProps({ ampel: { type: String, default: 'grey' }, compact: Boolean })
const { t } = useI18n()
const cfg = computed(() => ampelOf(props.ampel))
</script>
