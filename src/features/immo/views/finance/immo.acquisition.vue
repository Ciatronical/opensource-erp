<!-- src/features/immo/views/finance/immo.acquisition.vue -->
<!--
    Ankauf ("Haus kaufen"): Kandidaten nach Stand als Pipeline, Kandidaten anlegen, mehrere Kandidaten vergleichen.
    Die Rechnung (Rendite, Cashflow ...) steht in der Akte des Kandidaten; verglichen werden die Basisfälle.
-->
<template>
    <div class="u4-stack">
        <page-header :title="t('immo.finance.acq.title')" :subtitle="t('immo.finance.acq.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
                <v-btn v-if="selected.length >= 2" variant="tonal" size="small" prepend-icon="mdi-scale-balance" @click="compare">{{ t('immo.finance.acq.compare', { n: selected.length }) }}</v-btn>
                <v-btn class="u4-labelled" v-if="store.can('prospect.write')" color="primary" variant="flat" prepend-icon="mdi-plus" @click="create_open = true">{{ t('immo.finance.acq.create') }}</v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="loading && !prospects.length" indeterminate />
        <v-alert v-else-if="missing" type="info" variant="tonal">{{ t('immo.finance.not_available') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else>
            <div v-if="!prospects.length" class="u4-empty">
                <v-icon size="x-large">mdi-home-search-outline</v-icon>
                <p>{{ t('immo.finance.acq.empty') }}</p>
                <p class="u4-small">{{ t('immo.finance.acq.empty_hint') }}</p>
                <v-btn class="u4-labelled" v-if="store.can('prospect.write')" color="primary" variant="flat" prepend-icon="mdi-plus" @click="create_open = true">{{ t('immo.finance.acq.create') }}</v-btn>
            </div>
            <template v-else>
                <p class="u4-note">{{ t('immo.finance.acq.select_hint') }}</p>
                <div class="u4-pipeline">
                    <section v-for="col in columns" :key="col.code" class="u4-pipeline__col" :aria-label="col.name">
                        <h3 class="u4-pipeline__head">{{ col.name }} <span class="u4-muted">({{ col.items.length }})</span></h3>
                        <ul class="u4-card-list">
                            <li v-for="p in col.items" :key="p.id" class="u4-card">
                                <div class="u4-row">
                                    <v-checkbox-btn v-model="selected" :value="p.id" :aria-label="t('immo.finance.acq.select')" density="compact" />
                                    <button type="button" class="u4-card__title u4-grow u4-link" @click="open(p)">{{ p.title || p.street || ('#' + p.id) }}</button>
                                </div>
                                <span class="u4-muted u4-small">{{ [p.zipcode, p.city].filter(Boolean).join(' ') }}</span>
                                <span v-if="p.asking_price">{{ formatMoney(p.asking_price) }}<template v-if="p.rent_net_cold_yearly"> · {{ t('immo.finance.acq.factor', { n: formatNumber(p.asking_price / p.rent_net_cold_yearly, 1) }) }}</template></span>
                                <span v-if="p.deadline_for_offer_on" class="u4-small">{{ t('immo.finance.acq.offer_until', { date: formatDate(p.deadline_for_offer_on) }) }}</span>
                            </li>
                        </ul>
                    </section>
                </div>
                <section-card v-if="closed.length" :title="t('immo.finance.acq.closed')" icon="mdi-archive-outline">
                    <ul class="u4-card-list">
                        <li v-for="p in closed" :key="p.id" class="u4-row">
                            <button type="button" class="u4-link u4-grow" @click="open(p)">{{ p.title || p.street || ('#' + p.id) }}</button>
                            <v-chip size="small" variant="tonal">{{ catLabel('prospect_statuses_immo', p.status_code) }}</v-chip>
                        </li>
                    </ul>
                </section-card>
            </template>
        </template>

        <prospect-create-dialog v-model="create_open" @saved="open" />

        <v-dialog v-model="compare_open" max-width="1200" :fullscreen="display.xs.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.acq.compare_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="compare_open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <v-alert v-if="compare_error" type="error" variant="tonal" density="compact">{{ store.errorText(compare_error) }}</v-alert>
                    <v-progress-linear v-if="comparing" indeterminate />
                    <template v-if="comparison">
                        <v-alert v-if="comparison.without_calc?.length" type="warning" variant="tonal" density="compact">{{ t('immo.finance.acq.without_calc', { n: comparison.without_calc.length }) }}</v-alert>
                        <v-select v-model="metric" :items="metric_items" :label="t('immo.finance.acq.rank_by')" density="compact" @update:model-value="compare" />
                        <div class="u4-table-wrap">
                            <table class="u4-table">
                                <thead>
                                    <tr>
                                        <th>{{ t('immo.finance.acq.rank') }}</th><th class="u4-acq__title">{{ t('immo.finance.acq.candidate') }}</th><th class="u4-num">{{ t('immo.finance.acq.f_price') }}</th>
                                        <th class="u4-num">{{ t('immo.finance.kpi.gross_yield') }}</th><th class="u4-num">{{ t('immo.finance.kpi.net_yield') }}</th><th class="u4-num">{{ t('immo.finance.kpi.factor') }}</th>
                                        <th class="u4-num">{{ t('immo.finance.kpi.cf_after_tax') }}</th><th class="u4-num">{{ t('immo.finance.kpi.dscr') }}</th><th class="u4-num">{{ t('immo.finance.kpi.equity_return') }}</th>
                                    </tr>
                                </thead>
                                <tbody>
                                    <tr v-for="r in comparison.rows" :key="r.prospect_id" class="u4-clickable" @click="open({ id: r.prospect_id })">
                                        <td><v-icon v-if="r.prospect_id === comparison.best_prospect_id" icon="mdi-trophy-outline" size="small" /> {{ r.rank }}</td>
                                        <td class="u4-acq__title">{{ r.title }}</td>
                                        <td class="u4-num">{{ formatMoney(r.purchase_price) }}</td>
                                        <td class="u4-num">{{ formatPercent(r.gross_yield_pct) }}</td>
                                        <td class="u4-num">{{ formatPercent(r.net_yield_pct) }}</td>
                                        <td class="u4-num">{{ formatNumber(r.price_factor, 1) }}</td>
                                        <td class="u4-num">{{ formatMoney(r.cashflow_after_tax) }}</td>
                                        <td class="u4-num">{{ formatNumber(r.dscr, 2) }}</td>
                                        <td class="u4-num">{{ formatPercent(r.equity_return_pct) }}</td>
                                    </tr>
                                </tbody>
                            </table>
                        </div>
                        <p class="u4-note">{{ t('immo.finance.acq.compare_note') }}</p>
                    </template>
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="compare_open = false">{{ t('immo.close') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatNumber, formatPercent } from '../../composables/useImmoFormat.js'
import { catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import ProspectCreateDialog from '../../components/finance/prospect-create-dialog.vue'
import '../../components/finance/finance.css'

const { t } = useI18n()
const router = useRouter()
const display = useDisplay()
const store = immoStore()

const prospects = ref([])
const statuses = ref([])
const loading = ref(false)
const missing = ref(false)
const error = ref(null)
const create_open = ref(false)
const selected = ref([])
const compare_open = ref(false)
const comparison = ref(null)
const comparing = ref(false)
const compare_error = ref(null)
const metric = ref('net_yield')
const metric_items = computed(() => ['net_yield', 'gross_yield', 'price_factor', 'cashflow_after_tax', 'dscr', 'equity_return'].map(value => ({ value, title: t(`immo.finance.acq.metric.${value}`) })))

const columns = computed(() => statuses.value.filter(s => !s.is_final).map(s => ({ ...s, items: prospects.value.filter(p => p.status_code === s.code) })).filter(c => c.items.length))
const closed = computed(() => {
    const finals = new Set(statuses.value.filter(s => s.is_final).map(s => s.code))
    return prospects.value.filter(p => finals.has(p.status_code))
})

async function load() {
    loading.value = true
    error.value = null
    missing.value = false
    try {
        const [res, st] = await store.immoBatch([{ fn: 'getImmoProspects', payload: {} }, { fn: 'entityList', payload: { entity: 'prospect_statuses_immo', limit: 100, sort: 'sort' } }])
        prospects.value = res.prospects || []
        statuses.value = (st.rows || []).map(r => ({ code: r.key, name: catLabel('prospect_statuses_immo', r.key, r.label), is_final: !!r.values.is_final }))
        await ensureCatalog('prospect_statuses_immo')
    } catch (e) {
        if (e.isMissing) missing.value = true
        else error.value = e
    } finally {
        loading.value = false
    }
}

function open(p) { router.push({ name: 'immo-prospect', params: { id: String(p.id) } }) }

async function compare() {
    compare_open.value = true
    comparing.value = true
    compare_error.value = null
    try {
        comparison.value = await store.immoCall('compareImmoProspects', { prospect_ids: selected.value, metric: metric.value })
    } catch (e) {
        compare_error.value = e
    } finally {
        comparing.value = false
    }
}

onMounted(load)
</script>

<style scoped>
.u4-acq__title { min-width: 14rem; }
.u4-pipeline { display: flex; gap: var(--oserp-gap); overflow-x: auto; align-items: flex-start; padding-bottom: var(--oserp-gap-sm); }
.u4-pipeline__col { flex: 0 0 15rem; min-width: 0; background: var(--oserp-surface-soft); border-radius: var(--oserp-radius); padding: var(--oserp-gap-sm); }
.u4-pipeline__head { font-size: 0.9rem; margin: 0 0 var(--oserp-gap-sm); }
.u4-link { background: none; border: 0; padding: 0; font: inherit; color: var(--oserp-primary); cursor: pointer; text-align: left; }
.u4-link:hover { text-decoration: underline; }
@media (max-width: 600px) {
    .u4-pipeline { flex-direction: column; overflow: visible; }
    .u4-pipeline__col { flex: 1 1 auto; width: 100%; }
}
</style>
