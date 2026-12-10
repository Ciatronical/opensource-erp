<!-- src/features/immo/views/money/immo.money-accounts.vue -->
<!--
    Mietkonten und Rückstandsliste: Alterung der offenen Posten, alle Verträge mit Rückstand (Verzugstage, Hinweis auf
    kündigungsrelevanten Rückstand nach § 543 Abs. 2 Satz 1 Nr. 3 BGB), Suche zum Mietkonto eines Vertrags.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.money.accounts.title')" :subtitle="t('immo.money.accounts.subtitle')">
            <template #actions>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-refresh" :loading="loading" @click="load">{{ t('immo.refresh') }}</v-btn>
            </template>
        </page-header>
        <money-tabs :counts="{ accounts: rows.length }" />

        <money-owner-gate>
            <v-alert v-if="!store.can('payment.read')" type="warning" variant="tonal">{{ t('immo.money.no_right') }}</v-alert>
            <template v-else>
                <section-card :title="t('immo.money.accounts.search')" icon="mdi-magnify" class="mb-4">
                    <money-contract-picker v-model="picked" :label="t('immo.money.accounts.search_label')" />
                </section-card>

                <v-progress-linear v-if="loading && !data" indeterminate />
                <v-alert v-else-if="error" type="error" variant="tonal">
                    {{ store.errorText(error) }}
                    <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
                </v-alert>
                <template v-else-if="data">
                    <div class="immo-money-ac__aging">
                        <div v-for="b in buckets" :key="b.key" class="immo-money-ac__bucket">
                            <span>{{ t(`immo.money.accounts.aging.${b.key}`) }}</span>
                            <strong><money-amount :value="b.value" /></strong>
                            <span class="immo-money-ac__bar"><i :style="{ width: b.pct + '%' }" :class="`immo-money-ac__bar--${b.key}`" /></span>
                        </div>
                        <div class="immo-money-ac__bucket immo-money-ac__bucket--total">
                            <span>{{ t('immo.money.accounts.total_open') }}</span><strong><money-amount :value="data.total_open" /></strong>
                            <span>{{ t('immo.money.accounts.credit_total') }}: <money-amount :value="data.credit_total" /></span>
                        </div>
                    </div>

                    <section-card :title="t('immo.money.accounts.arrears')" icon="mdi-alert-circle-outline" plain>
                        <div v-if="!rows.length" class="immo-money-ac__empty">
                            <v-icon size="x-large">mdi-check-circle-outline</v-icon>
                            <p>{{ t('immo.money.accounts.none') }}</p>
                        </div>
                        <div v-else class="immo-money-ac__scroll">
                            <v-table density="compact">
                                <thead>
                                    <tr><th>{{ t('immo.money.contract') }}</th><th>{{ t('immo.money.accounts.tenant') }}</th><th class="text-end">{{ t('immo.money.accounts.overdue') }}</th><th class="text-end">{{ t('immo.money.accounts.oldest') }}</th><th class="text-end">{{ t('immo.money.accounts.days') }}</th><th>{{ t('immo.money.accounts.state') }}</th><th /></tr>
                                </thead>
                                <tbody>
                                    <tr v-for="r in rows" :key="r.contract_id">
                                        <td><router-link :to="{ name: 'immo-money-account', params: { id: String(r.contract_id) } }">{{ names[r.contract_id] || '#' + r.contract_id }}</router-link></td>
                                        <td>{{ r.party }}</td>
                                        <td class="text-end"><money-amount :value="r.overdue" /></td>
                                        <td class="text-end">{{ formatDate(r.oldest_due) }}</td>
                                        <td class="text-end"><v-chip size="x-small" variant="tonal" :color="r.days > 60 ? 'error' : r.days > 14 ? 'warning' : undefined">{{ r.days }}</v-chip></td>
                                        <td>
                                            <v-tooltip v-if="r.threshold" location="top" :text="t('immo.money.accounts.law543_tip', { months: formatNumber(r.months, 1), terms: r.terms })">
                                                <template #activator="{ props: tip }"><v-chip v-bind="tip" size="x-small" color="error" prepend-icon="mdi-gavel">{{ t('immo.money.accounts.law543') }}</v-chip></template>
                                            </v-tooltip>
                                            <v-chip v-if="r.plan_id" size="x-small" variant="tonal" prepend-icon="mdi-calendar-clock">{{ t('immo.money.accounts.has_plan') }}</v-chip>
                                            <v-chip v-else-if="r.level" size="x-small" variant="tonal">{{ catLabel('dunning_levels_immo', r.level, r.level) }}</v-chip>
                                        </td>
                                        <td class="text-end">
                                            <v-btn size="x-small" variant="text" :to="{ name: 'immo-money-account', params: { id: String(r.contract_id) } }">{{ t('immo.money.accounts.open_account') }}</v-btn>
                                            <v-btn size="x-small" variant="tonal" :disabled="!store.can('dunning.write')" :to="{ name: 'immo-money-dunning', query: { contract: String(r.contract_id) } }">{{ t('immo.money.accounts.dun') }}</v-btn>
                                        </td>
                                    </tr>
                                </tbody>
                            </v-table>
                        </div>
                        <p class="immo-money-ac__law">{{ t('immo.money.accounts.law') }}</p>
                    </section-card>
                </template>
            </template>
        </money-owner-gate>
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import MoneyTabs from '../../components/money/money-tabs.vue'
import MoneyOwnerGate from '../../components/money/money-owner-gate.vue'
import MoneyAmount from '../../components/money/money-amount.vue'
import MoneyContractPicker from '../../components/money/money-contract-picker.vue'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'
import { catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { immoStore } from '../../stores/immo.store.js'

const { t } = useI18n()
const router = useRouter()
const store = immoStore()
const data = ref(null)
const proposals = ref([])
const names = ref({})
const loading = ref(false)
const error = ref(null)
const picked = ref(null)

const buckets = computed(() => {
    const a = data.value?.aging || {}
    const keys = ['not_due', 'd0_30', 'd31_60', 'd61_90', 'd90_plus']
    const max = Math.max(1, ...keys.map(k => Number(a[k] || 0)))
    return keys.map(key => ({ key, value: a[key] || 0, pct: (Number(a[key] || 0) / max) * 100 }))
})
const rows = computed(() => (data.value?.contracts || []).filter(c => Number(c.overdue) > 0.004).map(c => {
    const p = proposals.value.find(x => x.contract_id === c.contract_id)
    return {
        contract_id: c.contract_id, party: c.party, overdue: c.overdue, oldest_due: c.oldest_due, plan_id: c.plan_id, level: c.level,
        days: Math.max(0, ...(c.items || []).map(i => Number(i.days_overdue) || 0)),
        threshold: !!p?.arrears?.threshold_reached, months: p?.arrears?.arrears_months, terms: p?.arrears?.terms,
    }
}).sort((a, b) => b.days - a.days))

async function load() {
    if (!store.owner_id) return
    loading.value = true
    error.value = null
    try {
        const calls = [{ fn: 'immo_api_open_items', payload: { owner_id: store.owner_id } }]
        if (store.can('dunning.write')) calls.push({ fn: 'immo_api_dunning_proposals', payload: { owner_id: store.owner_id } })
        const res = await store.immoBatch(calls)
        data.value = res[0]
        proposals.value = res[1]?.items || []
        const ids = (data.value.contracts || []).map(c => c.contract_id)
        if (ids.length) {
            const l = await store.immoCall('entityLookup', { entity: 'contracts_immo', ids, limit: 200 })
            names.value = Object.fromEntries((l.items || []).map(i => [i.key, i.label]))
        }
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(picked, (id) => { if (id) router.push({ name: 'immo-money-account', params: { id: String(id) } }) })
watch(() => store.owner_id, load)
onMounted(() => { ensureCatalog('dunning_levels_immo'); load() })
</script>

<style scoped>
.immo-money-ac__aging { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-lg); }
.immo-money-ac__bucket { display: flex; flex-direction: column; gap: var(--oserp-gap-xs); padding: var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-ac__bucket strong { font-size: 1.125rem; color: inherit; }
.immo-money-ac__bucket--total { background: var(--oserp-primary-faint); border-color: var(--oserp-primary); }
.immo-money-ac__bar { display: block; height: 6px; background: var(--oserp-surface-soft); border-radius: 3px; overflow: hidden; }
.immo-money-ac__bar i { display: block; height: 100%; border-radius: 3px; background: var(--oserp-primary); }
.immo-money-ac__bar--d61_90, .immo-money-ac__bar--d90_plus { background: rgb(var(--v-theme-error)) !important; }
.immo-money-ac__bar--d31_60 { background: rgb(var(--v-theme-warning)) !important; }
.immo-money-ac__scroll { overflow-x: auto; }
.immo-money-ac__empty { display: flex; flex-direction: column; align-items: center; padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); }
.immo-money-ac__law { margin: 0; padding: var(--oserp-gap) var(--oserp-gap-lg); font-size: 0.8125rem; color: var(--oserp-text-muted); }
</style>
