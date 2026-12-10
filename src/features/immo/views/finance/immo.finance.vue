<!-- src/features/immo/views/finance/immo.finance.vue -->
<!-- Finanzen: Darlehen (mit Zinsbindungs-Radar), Steuer und Empfehlungen; der Reiter steht in der Adresse (?tab=loans|tax|recommendations) -->
<template>
    <div class="u4-stack">
        <page-header :title="t('immo.finance.title')" :subtitle="t('immo.finance.subtitle')" />
        <v-tabs v-model="tab" show-arrows density="comfortable" class="u4-tabs">
            <v-tab class="u4-labelled" v-for="x in tabs" :key="x.key" :value="x.key" :prepend-icon="x.icon">{{ t(`immo.finance.tab.${x.key}`) }}</v-tab>
        </v-tabs>
        <finance-loans-tab v-if="tab === 'loans'" />
        <finance-tax-tab v-else-if="tab === 'tax'" />
        <finance-recommendations v-else area="finance" :owner_id="store.owner_id" />
    </div>
</template>

<script setup>
import { ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import { immoStore } from '../../stores/immo.store.js'
import FinanceLoansTab from '../../components/finance/finance-loans-tab.vue'
import FinanceTaxTab from '../../components/finance/finance-tax-tab.vue'
import FinanceRecommendations from '../../components/finance/finance-recommendations.vue'
import '../../components/finance/finance.css'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const store = immoStore()

const tabs = [{ key: 'loans', icon: 'mdi-bank-outline' }, { key: 'tax', icon: 'mdi-file-percent-outline' }, { key: 'recommendations', icon: 'mdi-lightbulb-on-outline' }]
const tab = ref(tabs.some(x => x.key === route.query.tab) ? route.query.tab : 'loans')
watch(tab, v => { if (route.query.tab !== v) router.replace({ query: { ...route.query, tab: v } }) })
watch(() => route.query.tab, v => { if (v && v !== tab.value && tabs.some(x => x.key === v)) tab.value = v })
</script>
