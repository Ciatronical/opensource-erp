<!-- src/features/immo/components/object/object-result.vue -->
<!--
    Ergebnis eines Hauses oder Eigentümers für ein Jahr (Reiter „Ergebnis“ der Objektakte): Einnahmen, Ausgaben, Gewinn,
    Vorjahr und Hochrechnung. Die Datenbank rechnet (immo_api_profit_badge, Recht ledger.view_profit); hier wird nur angezeigt.
    Ohne gewählten Eigentümer bietet das Haus eine Auswahl an.
    Props: scope { type: building|owner, id }
-->
<template>
    <div class="or tf" data-test="object-result">
        <div class="or__bar">
            <v-select v-if="scope.type !== 'owner' && !store.owner_id" v-model="owner" :items="owners" item-title="label" item-value="key" density="compact" hide-details :label="t('immo.objtab.result_owner')" class="or__pick" data-test="result-owner" />
            <v-text-field v-model="year" type="number" density="compact" hide-details :label="t('immo.objtab.result_year')" class="or__year" data-test="result-year" />
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <v-alert v-else-if="missing" type="info" variant="tonal" icon="mdi-timer-sand" density="compact">{{ t('immo.objtab.result_missing') }}</v-alert>
        <p v-else-if="!owner_id" class="or__muted" data-test="result-no-owner">{{ t('immo.objtab.result_pick_owner') }}</p>
        <template v-else-if="data">
            <dl class="or__kpis" data-test="result-kpis">
                <div><dt>{{ t('immo.objtab.income') }}</dt><dd>{{ formatMoney(data.income) }}</dd></div>
                <div><dt>{{ t('immo.objtab.expense') }}</dt><dd>{{ formatMoney(data.expense) }}</dd></div>
                <div><dt>{{ t('immo.objtab.profit') }}</dt><dd class="or__profit" :data-light="data.traffic_light">{{ formatMoney(data.profit) }}</dd></div>
                <div><dt>{{ t('immo.objtab.prev_year') }}</dt><dd>{{ formatMoney(data.prev_year_profit) }}</dd></div>
                <div v-if="data.forecast"><dt>{{ t('immo.objtab.forecast') }}</dt><dd>{{ formatMoney(forecast) }}</dd></div>
            </dl>
            <p class="or__muted">{{ t('immo.objtab.result_help') }}</p>
        </template>
        <div class="or__bar">
            <v-btn class="tf-labelled" variant="tonal" size="small" prepend-icon="mdi-chart-line" :to="{ name: 'immo-money' }">{{ t('immo.objtab.open_result') }}</v-btn>
        </div>
    </div>
</template>

<script setup>
import '../tariff/tariff.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatMoney } from '../../composables/useImmoFormat.js'

const props = defineProps({ scope: { type: Object, required: true } })
const { t } = useI18n()
const store = immoStore()
const loading = ref(false)
const missing = ref(false)
const error = ref(null)
const data = ref(null)
const owners = ref([])
const owner = ref(props.scope.type === 'owner' ? Number(props.scope.id) : (store.owner_id || null))
const year = ref(new Date().getFullYear())

const owner_id = computed(() => (props.scope.type === 'owner' ? Number(props.scope.id) : owner.value))
const forecast = computed(() => Number(data.value?.profit || 0) + Number(data.value?.forecast?.expected_income || 0) - Number(data.value?.forecast?.expected_expense || 0))

async function load() {
    error.value = null; missing.value = false; data.value = null
    if (!owner_id.value) return
    loading.value = true
    try {
        const payload = { owner_id: owner_id.value, year: Number(year.value), basis: 'cash' }
        if (props.scope.type === 'building') payload.building_id = Number(props.scope.id)
        data.value = await store.immoCall('immo_api_profit_badge', payload)
    } catch (e) {
        if (e.isMissing) missing.value = true
        else error.value = e
    } finally {
        loading.value = false
    }
}
onMounted(async () => {
    if (props.scope.type !== 'owner') {
        try { owners.value = (await store.immoCall('entityList', { entity: 'owners_immo', limit: 200 }))?.rows || [] } catch { /* Auswahl bleibt leer */ }
    }
    load()
})
watch([owner, year, () => props.scope.id], load)
</script>

<style scoped>
.or__bar { display: flex; gap: var(--oserp-gap-sm); flex-wrap: wrap; margin-bottom: var(--oserp-gap); align-items: center; }
.or__pick { max-width: 22rem; flex: 1 1 14rem; }
.or__year { max-width: 8rem; flex: 0 0 8rem; }
.or__kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(10rem, 1fr)); gap: var(--oserp-gap); margin: 0 0 var(--oserp-gap); }
.or__kpis dt { color: var(--oserp-text-muted); }
.or__kpis dd { margin: 0; font-size: 1.25rem; font-weight: 600; }
.or__profit[data-light='red'] { color: rgb(var(--v-theme-error)); }
.or__profit[data-light='green'] { color: rgb(var(--v-theme-success)); }
.or__muted { color: var(--oserp-text-muted); }
</style>
