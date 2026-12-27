<!-- src/features/immo/components/place/place-meters.vue -->
<!--
    Zähler eines Hauses (Gemeinschaft) oder einer Wohnung als Zeilen: Medium, Zählernummer, letzter Stand mit Datum.
    Je Zeile „Ablesen“ (Stand eintragen) und – nur bei Strom- und Gaszählern – „Tarifcheck“. Ein Klick auf die Zeile öffnet die Zählerakte.
    Props: meters [{ id, name, medium_code, medium_name, serial_no, location, last_value, last_date, unit_symbol, has_tariff, point_kind_code }]
    Events: changed (nach einer Ablesung)
-->
<template>
    <div class="pm">
        <p v-if="!meters.length" class="pm__none">{{ t('immo.place.no_meters') }}</p>
        <ul v-else class="pm__list">
            <li v-for="m in meters" :key="m.id" class="pm__row" :data-immo-meter="m.id">
                <router-link :to="{ name: 'immo-meter-point', params: { id: String(m.id) } }" class="pm__main">
                    <v-icon :icon="ICONS[m.medium_code] || 'mdi-counter'" :color="COLORS[m.medium_code]" size="26" />
                    <span class="pm__text">
                        <strong>{{ title(m) }}</strong>
                        <span v-if="m.last_date">{{ formatNumber(m.last_value, digits(m)) }} {{ m.unit_symbol || '' }} · {{ formatDate(m.last_date) }}</span>
                        <span v-else class="pm__warn">{{ m.point_kind_code === 'virtual' ? t('immo.place.meter_virtual') : t('immo.place.meter_no_reading') }}</span>
                        <small v-if="m.location">{{ m.location }}</small>
                    </span>
                </router-link>
                <div class="pm__actions">
                    <v-btn v-if="can_read && m.point_kind_code !== 'virtual'" variant="tonal" color="primary" prepend-icon="mdi-pencil-plus-outline" @click="read(m)">{{ t('immo.place.read') }}</v-btn>
                    <v-btn v-if="m.has_tariff" variant="text" color="primary" prepend-icon="mdi-scale-balance" :to="{ name: 'immo-meter-point', params: { id: String(m.id) }, query: { tab: 'tariff' } }">{{ t('immo.place.tariff') }}</v-btn>
                </div>
            </li>
        </ul>
        <immo-reading-dialog v-model="read_open" :point="read_point" @saved="emit('changed')" />
    </div>
</template>

<script setup>
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'
import ImmoReadingDialog from '../meters/immo-reading-dialog.vue'

defineProps({ meters: { type: Array, default: () => [] } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()
const can_read = computed(() => store.can('reading.write'))
const ICONS = { electricity: 'mdi-flash', gas: 'mdi-fire', lpg: 'mdi-fire', oil: 'mdi-barrel', heat: 'mdi-radiator', district_heat: 'mdi-radiator', water_cold: 'mdi-water', water_hot: 'mdi-water-thermometer', sewage: 'mdi-pipe', waste: 'mdi-trash-can-outline' }
const COLORS = { electricity: 'amber-darken-2', gas: 'deep-orange', lpg: 'deep-orange', heat: 'red', district_heat: 'red', water_cold: 'blue', water_hot: 'pink-darken-1' }
const read_open = ref(false)
const read_point = ref(null)

// „Strom 19749129“: Medium kurz und Zählernummer; ohne Nummer die Bezeichnung
const title = (m) => (m.serial_no ? `${String(m.medium_name || '').split(/[ (]/)[0]} ${m.serial_no}` : m.name)
const digits = (m) => (Number.isInteger(Number(m.last_value)) ? 0 : 2)
function read(m) { read_point.value = m; read_open.value = true }
</script>

<style scoped>
.pm__none { margin: 0; }
.pm__list { list-style: none; margin: 0; padding: 0; }
.pm__row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm) var(--oserp-gap); padding: var(--oserp-gap-sm) 0; border-top: 1px solid var(--oserp-border-soft); }
.pm__row:first-child { border-top: 0; }
.pm__main { display: flex; align-items: center; gap: var(--oserp-gap); flex: 1 1 220px; min-width: 0; color: inherit !important; text-decoration: none !important; }
.pm__text { display: flex; flex-direction: column; min-width: 0; }
.pm__text strong { font-size: 1rem; }
.pm__text small { opacity: 0.75; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.pm__warn { color: rgb(var(--v-theme-warning)); font-weight: 600; }
.pm__actions { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); }
.pm__actions :deep(.v-btn) { min-height: 40px; text-transform: none; }
</style>
