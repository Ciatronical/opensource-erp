<!-- src/features/immo/components/object/object-tariff.vue -->
<!--
    Lieferverträge (Strom, Gas, Wasser …) eines Hauses oder Eigentümers mit Ampel (Reiter „Lieferverträge“ der Objektakte).
    Die Datenbank rechnet die Ampel (getTariffOverview); ein Klick führt zum Vertrag mit Vergleich.
    Props: scope { type: building|owner, id }
-->
<template>
    <div class="ot tf" data-test="object-tariff">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <v-alert v-else-if="missing" type="info" variant="tonal" icon="mdi-timer-sand" density="compact">{{ t('immo.tariff.missing') }}</v-alert>
        <p v-else-if="loaded && !contracts.length" class="ot__muted" data-test="object-tariff-empty">{{ t('immo.objtab.tariff_empty') }}</p>
        <ul v-else-if="contracts.length" class="ot__list">
            <li v-for="c in contracts" :key="c.contract_id">
                <router-link :to="{ name: 'immo-supply-contract', params: { id: String(c.contract_id) } }" class="ot__row" :data-contract="c.contract_id" :data-ampel="c.ampel">
                    <v-icon :icon="mediumIcon(c.medium_code)" />
                    <span class="ot__title">
                        <strong>{{ c.supplier_name || t('immo.tariff.no_supplier') }}</strong>
                        <span class="ot__muted">{{ [catLabel('media_immo', c.medium_code), c.tariff_name].filter(Boolean).join(' · ') }}</span>
                    </span>
                    <span v-if="Number(c.saving_year) > 0" class="ot__muted">{{ t('immo.dashboard.tariff_saving', { saving: formatMoney(c.saving_year) }) }}</span>
                    <tariff-ampel :ampel="c.ampel" />
                </router-link>
            </li>
        </ul>
        <div class="ot__bar">
            <v-btn class="tf-labelled" variant="tonal" size="small" prepend-icon="mdi-flash-alert-outline" :to="{ name: 'immo-tariff' }">{{ t('immo.objtab.open_tariff') }}</v-btn>
        </div>
    </div>
</template>

<script setup>
import '../tariff/tariff.css'
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatMoney } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { mediumIcon } from '../tariff/useTariff.js'
import TariffAmpel from '../tariff/tariff-ampel.vue'

const props = defineProps({ scope: { type: Object, required: true } })
const { t } = useI18n()
const store = immoStore()
const loading = ref(false)
const loaded = ref(false)
const missing = ref(false)
const error = ref(null)
const data = ref({})
const contracts = computed(() => data.value.contracts || [])

async function load() {
    loading.value = true; error.value = null; missing.value = false
    try {
        data.value = (await store.immoCall('getTariffOverview', { [`${props.scope.type}_id`]: Number(props.scope.id) })) || {}
        loaded.value = true
    } catch (e) {
        if (e.isMissing) missing.value = true
        else error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => [props.scope.type, props.scope.id], load, { immediate: true })
</script>

<style scoped>
.ot__list { list-style: none; margin: 0; padding: 0; }
.ot__row { display: flex; gap: var(--oserp-gap-sm); align-items: center; padding: var(--oserp-gap-sm) 0; border-bottom: 1px solid var(--oserp-border); color: inherit; text-decoration: none; flex-wrap: wrap; }
.ot__title { display: flex; flex-direction: column; flex: 1 1 12rem; min-width: 0; overflow-wrap: anywhere; }
.ot__muted { color: var(--oserp-text-muted); }
.ot__bar { margin-top: var(--oserp-gap); }
</style>
