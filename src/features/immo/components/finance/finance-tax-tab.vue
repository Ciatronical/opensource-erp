<!-- src/features/immo/components/finance/finance-tax-tab.vue -->
<!-- Steuer: Eigentümer und Jahr wählen, darunter Abschreibung, Erhaltungsaufwand, Anlage V, Grundsteuer und Spekulationsfrist -->
<template>
    <div class="u4-stack">
        <div class="u4-note u4-note--legal"><v-icon icon="mdi-scale-balance" size="small" /> {{ t('immo.finance.tax.no_advice') }}</div>
        <div class="u4-row">
            <v-select v-if="!store.owner_id" v-model="owner" :items="owners" item-title="label" item-value="key" :label="t('immo.finance.tax.owner')" density="compact" hide-details class="u4-tax__owner" />
            <v-text-field v-model.number="year" type="number" min="2000" max="2100" :label="t('immo.finance.tax.year')" density="compact" hide-details class="u4-tax__year" />
            <v-btn-toggle v-model="section" mandatory density="comfortable" divided color="primary" class="u4-tax__sections">
                <v-btn class="u4-labelled" v-for="s in sections" :key="s.key" :value="s.key" :prepend-icon="s.icon" size="small">{{ t(`immo.finance.tax.s.${s.key}`) }}</v-btn>
            </v-btn-toggle>
        </div>
        <v-alert v-if="!owner && section !== 'property'" type="info" variant="tonal" density="compact">{{ t('immo.finance.tax.pick_owner') }}</v-alert>
        <template v-else>
            <tax-depreciation v-if="section === 'depreciation'" :owner_id="owner" :year="Number(year)" />
            <tax-capex v-else-if="section === 'capex'" :owner_id="owner" />
            <tax-annex v-else-if="section === 'annex'" :owner_id="owner" :year="Number(year)" />
            <tax-property v-else-if="section === 'property'" :year="Number(year)" />
            <tax-speculation v-else :owner_id="owner" />
        </template>
    </div>
</template>

<script setup>
import { onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import TaxDepreciation from './tax-depreciation.vue'
import TaxCapex from './tax-capex.vue'
import TaxAnnex from './tax-annex.vue'
import TaxProperty from './tax-property.vue'
import TaxSpeculation from './tax-speculation.vue'
import './finance.css'

const { t } = useI18n()
const store = immoStore()

const owners = ref([])
const owner = ref(store.owner_id || null)
const year = ref(new Date().getFullYear())
const section = ref('depreciation')
const sections = [
    { key: 'depreciation', icon: 'mdi-chart-line-variant' }, { key: 'capex', icon: 'mdi-hammer-wrench' }, { key: 'annex', icon: 'mdi-file-table-outline' },
    { key: 'property', icon: 'mdi-city-variant-outline' }, { key: 'speculation', icon: 'mdi-timer-sand' },
]

onMounted(async () => {
    try {
        owners.value = (await store.immoCall('entityLookup', { entity: 'owners_immo', q: '', limit: 100 })).items || []
        if (!owner.value && owners.value.length === 1) owner.value = owners.value[0].key
    } catch { owners.value = [] }
})
watch(() => store.owner_id, v => { if (v) owner.value = v })
</script>

<style scoped>
.u4-tax__owner { max-width: 18rem; min-width: 12rem; }
.u4-tax__year { max-width: 7rem; }
.u4-tax__sections { flex-wrap: wrap; height: auto; }
</style>
