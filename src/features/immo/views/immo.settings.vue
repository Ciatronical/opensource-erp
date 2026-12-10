<!-- src/features/immo/views/immo.settings.vue -->
<!-- Einstellungen: Rechtsparameter, Prüfregeln, Rollen und Geltungsbereiche, Nummernkreise, Modul-Einstellungen, Selbstprüfung. -->
<template>
    <div>
        <page-header :title="t('immo.settings.title')" :subtitle="t('immo.settings.subtitle')" />
        <v-tabs v-model="tab" show-arrows>
            <v-tab v-for="x in tabs" :key="x.key" :value="x.key" :prepend-icon="x.icon">{{ t(`immo.settings.tab.${x.key}`) }}</v-tab>
        </v-tabs>
        <section-card class="immo-set__card">
            <component :is="current.component" :key="tab" />
        </section-card>
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import ImmoLegalParams from '../components/settings/immo-legal-params.vue'
import ImmoComplianceRules from '../components/settings/immo-compliance-rules.vue'
import ImmoRoles from '../components/settings/immo-roles.vue'
import ImmoNumberRanges from '../components/settings/immo-number-ranges.vue'
import ImmoSettingsList from '../components/settings/immo-settings-list.vue'
import ImmoSelfcheck from '../components/settings/immo-selfcheck.vue'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const tabs = [
    { key: 'settings', icon: 'mdi-tune', component: ImmoSettingsList },
    { key: 'legal', icon: 'mdi-gavel', component: ImmoLegalParams },
    { key: 'rules', icon: 'mdi-scale-balance', component: ImmoComplianceRules },
    { key: 'roles', icon: 'mdi-shield-account-outline', component: ImmoRoles },
    { key: 'numbers', icon: 'mdi-numeric', component: ImmoNumberRanges },
    { key: 'selfcheck', icon: 'mdi-heart-pulse', component: ImmoSelfcheck },
]
const tab = ref(tabs.some(x => x.key === route.query.tab) ? route.query.tab : 'settings')
const current = computed(() => tabs.find(x => x.key === tab.value) || tabs[0])
watch(tab, key => router.replace({ query: { ...route.query, tab: key } }))
</script>

<style>
.immo-set__bar { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-sm); }
.immo-set__filter { max-width: 320px; }
.immo-set__muted { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-set__empty { text-align: center; color: var(--oserp-text-muted); padding: var(--oserp-gap-lg); }
.immo-set__h { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); margin-bottom: var(--oserp-gap-xs); }
.immo-set__table { background: transparent; }
.immo-set__card { margin-top: var(--oserp-gap); }
</style>
