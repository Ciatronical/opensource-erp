<!-- src/features/immo/views/finance/immo.operations.vue -->
<!-- Betrieb: Pflichten, Technik, Energie, Versicherung, Mängel und Aufträge, Gewährleistung, Schlüssel, Neuvermietung, Empfehlungen -->
<template>
    <div class="u4-stack">
        <page-header :title="t('immo.finance.ops.title')" :subtitle="t('immo.finance.ops.subtitle')" />
        <div class="u4-row">
            <v-select v-model="building_id" :items="buildings" item-title="label" item-value="key" :label="t('immo.finance.ops.building')" density="compact" hide-details clearable class="u4-ops__building" />
            <v-btn class="u4-labelled" variant="tonal" size="small" prepend-icon="mdi-clipboard-check-outline" :to="{ name: 'immo-handover' }">{{ t('immo.finance.handover.start') }}</v-btn>
        </div>
        <v-tabs v-model="tab" show-arrows density="comfortable" class="u4-tabs">
            <v-tab v-for="x in tabs" :key="x" :value="x">{{ t(`immo.finance.ops.tab.${x}`) }}</v-tab>
        </v-tabs>
        <ops-obligations v-if="tab === 'obligations'" :building_id="building_id" />
        <immo-entity-list v-else-if="tab === 'assets'" :key="`a${building_id}`" entity="assets_immo" :parent_column="building_id ? 'building_id' : ''" :parent_id="building_id" :defaults="building_id ? { building_id: Number(building_id) } : {}" embedded :title="t('immo.finance.ops.tab.assets')" />
        <ops-energy v-else-if="tab === 'energy'" :building_id="building_id" />
        <ops-deadlines v-else-if="tab === 'insurance'" fn="immoInsuranceDeadlines" :title="t('immo.finance.ops.insurance_deadlines')" icon="mdi-umbrella-outline">
            <immo-entity-list entity="insurance_policies_immo" embedded :title="t('immo.finance.ops.policies')" />
            <immo-entity-list entity="claims_immo" embedded :title="t('immo.finance.ops.claims')" />
        </ops-deadlines>
        <div v-else-if="tab === 'defects'" :key="`d${building_id}`" class="u4-stack">
            <immo-entity-list entity="defects_immo" :parent_column="building_id ? 'building_id' : ''" :parent_id="building_id" :defaults="building_id ? { building_id: Number(building_id) } : {}" embedded :title="t('immo.finance.ops.defects')" />
            <immo-entity-list entity="work_orders_immo" :parent_column="building_id ? 'building_id' : ''" :parent_id="building_id" :defaults="building_id ? { building_id: Number(building_id) } : {}" embedded :title="t('immo.finance.ops.work_orders')" />
            <immo-entity-list entity="quotes_immo" embedded :title="t('immo.finance.ops.quotes')" />
        </div>
        <ops-deadlines v-else-if="tab === 'warranty'" fn="immoWarrantyDeadlines" :title="t('immo.finance.ops.warranty_deadlines')" icon="mdi-shield-check-outline" :building_id="building_id">
            <immo-entity-list :key="`w${building_id}`" entity="warranties_immo" :parent_column="building_id ? 'building_id' : ''" :parent_id="building_id" :defaults="building_id ? { building_id: Number(building_id) } : {}" embedded :title="t('immo.finance.ops.warranties')" />
        </ops-deadlines>
        <immo-entity-list v-else-if="tab === 'keys'" :key="`k${building_id}`" entity="keys_immo" :parent_column="building_id ? 'building_id' : ''" :parent_id="building_id" :defaults="building_id ? { building_id: Number(building_id) } : {}" embedded :title="t('immo.finance.ops.tab.keys')" />
        <ops-rental v-else-if="tab === 'rental'" />
        <finance-recommendations v-else area="operations" />
    </div>
</template>

<script setup>
import { onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import { immoStore } from '../../stores/immo.store.js'
import ImmoEntityList from '../../components/immo-entity-list.vue'
import OpsObligations from '../../components/finance/ops-obligations.vue'
import OpsEnergy from '../../components/finance/ops-energy.vue'
import OpsDeadlines from '../../components/finance/ops-deadlines.vue'
import OpsRental from '../../components/finance/ops-rental.vue'
import FinanceRecommendations from '../../components/finance/finance-recommendations.vue'
import '../../components/finance/finance.css'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const store = immoStore()
const tabs = ['obligations', 'assets', 'energy', 'insurance', 'defects', 'warranty', 'keys', 'rental', 'recommendations']
const tab = ref(tabs.includes(route.query.tab) ? route.query.tab : 'obligations')
const building_id = ref(route.query.building_id ? Number(route.query.building_id) : null)
const buildings = ref([])

watch(() => route.query.tab, v => { if (v && v !== tab.value) tab.value = v })
watch(tab, v => { if (route.query.tab !== v) router.replace({ query: { ...route.query, tab: v } }) })
onMounted(async () => {
    try { buildings.value = (await store.immoCall('entityList', { entity: 'buildings_immo', limit: 200 })).rows || [] } catch (e) { store.showError(e) }
})
</script>

<style scoped>
.u4-ops__building { max-width: 24rem; }
</style>
