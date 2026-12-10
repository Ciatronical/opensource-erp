<!-- src/features/immo/components/object/object-settlements.vue -->
<!--
    Abrechnungen eines Hauses (Reiter „Abrechnungen“ der Objektakte). Ein Aufruf: getSettlementDeadlineOverview {building_id} liefert Zeitraum, Frist und Stand je Abrechnung; hier wird nur gelistet.
    Props: building_id
-->
<template>
    <div class="os tf" data-test="object-settlements">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <p v-else-if="loaded && !rows.length" class="os__muted" data-test="object-settlements-empty">{{ t('immo.objtab.settlements_empty') }}</p>
        <ul v-else-if="rows.length" class="os__list">
            <li v-for="r in rows" :key="r.billing_group_id + ':' + r.period_from" class="os__row" data-test="object-settlement-row">
                <router-link :to="route_of(r)" class="os__name">{{ period_text(r) }}</router-link>
                <span class="os__muted">{{ deadline_text(r) }}</span>
                <v-chip size="x-small" variant="tonal" :color="AMPEL_COLOR[r.ampel]">{{ r.settlement_id ? catLabel('settlement_statuses_immo', r.status_code, r.status_code) : t('immo.objtab.not_started') }}</v-chip>
            </li>
        </ul>
        <div class="os__bar">
            <v-btn class="tf-labelled" variant="tonal" size="small" prepend-icon="mdi-calculator-variant-outline" :to="{ name: 'immo-billing' }">{{ t('immo.objtab.open_billing') }}</v-btn>
        </div>
    </div>
</template>

<script setup>
import '../tariff/tariff.css'
import { ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'

const props = defineProps({ building_id: { type: [Number, String], required: true } })
const { t } = useI18n()
const store = immoStore()
const loading = ref(false)
const loaded = ref(false)
const error = ref(null)
const rows = ref([])

const AMPEL_COLOR = { red: 'error', yellow: 'warning', green: 'success' }
/** Ziel: die Abrechnung, solange es noch keine gibt die Abrechnungsübersicht */
const route_of = r => (r.settlement_id ? { name: 'immo-settlement', params: { id: String(r.settlement_id) } } : { name: 'immo-billing' })
const period_text = r => `${formatDate(r.period_from)} – ${formatDate(r.period_to)}`
const deadline_text = r => (r.deadline_on ? t('immo.objtab.deadline', { date: formatDate(r.deadline_on), days: r.days_left }) : '')

async function load() {
    loading.value = true; error.value = null
    try {
        const res = await store.immoCall('getSettlementDeadlineOverview', { building_id: Number(props.building_id) })
        rows.value = res?.rows || []
        loaded.value = true
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => props.building_id, load, { immediate: true })
</script>

<style scoped>
.os__list { list-style: none; margin: 0; padding: 0; }
.os__row { display: grid; grid-template-columns: minmax(0, 3fr) minmax(0, 2fr) auto; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) 0; border-bottom: 1px solid var(--oserp-border); align-items: center; }
.os__name { font-weight: 600; overflow-wrap: anywhere; }
.os__muted { color: var(--oserp-text-muted); }
.os__bar { margin-top: var(--oserp-gap); }
@media (max-width: 600px) { .os__row { grid-template-columns: 1fr; gap: var(--oserp-gap-xs); } }
</style>
