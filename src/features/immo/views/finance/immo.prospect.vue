<!-- src/features/immo/views/finance/immo.prospect.vue -->
<!--
    Akte eines Kaufkandidaten: Überblick, Rechner (mit Szenarien), Prüfung (Due Diligence und Risikobericht), Finanzierungsangebote,
    Abschluss (Kaufpreisaufteilung, Überführung in den Bestand) und Dokumente.
-->
<template>
    <div class="u4-stack">
        <page-header :title="record?.label || t('immo.finance.prospect.title')" :subtitle="subtitle" :back-to="{ name: 'immo-acquisition' }">
            <v-chip v-if="record" size="small" variant="tonal">{{ catLabel('prospect_statuses_immo', values.status_code, record.labels?.status_code) }}</v-chip>
            <template #actions>
                <v-btn class="u4-labelled" v-if="record && store.can('prospect.write')" variant="tonal" size="small" prepend-icon="mdi-pencil" @click="edit_open = true">{{ t('immo.edit') }}</v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="loading && !record" indeterminate />
        <v-alert v-else-if="missing" type="info" variant="tonal">{{ t('immo.finance.not_available') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="record">
            <v-alert v-if="next_hint" type="info" variant="tonal" density="compact" icon="mdi-lightbulb-on-outline">{{ next_hint }}</v-alert>
            <v-tabs v-model="tab" show-arrows density="comfortable" class="u4-tabs">
                <v-tab class="u4-labelled" v-for="x in tabs" :key="x.key" :value="x.key" :prepend-icon="x.icon">{{ t(`immo.finance.prospect.tab.${x.key}`) }}</v-tab>
            </v-tabs>

            <div v-show="tab === 'overview'" class="u4-stack">
                <div class="u4-grid">
                    <finance-kpi :label="t('immo.finance.acq.f_price')" :value="formatMoney(values.asking_price)" />
                    <finance-kpi :label="t('immo.finance.acq.f_rent')" :value="formatMoney(values.rent_net_cold_yearly)" />
                    <finance-kpi :label="t('immo.finance.kpi.factor')" :value="factor" />
                    <finance-kpi :label="t('immo.finance.acq.f_area')" :value="values.living_area_m2 ? formatNumber(values.living_area_m2, 0) + ' m²' : ''" />
                    <finance-kpi :label="t('immo.finance.prospect.price_m2')" :value="price_m2" />
                    <finance-kpi :label="t('immo.finance.prospect.year_built')" :value="values.year_built" />
                </div>
                <section-card :title="t('immo.finance.prospect.data')" icon="mdi-card-text-outline">
                    <dl class="u4-dl">
                        <template v-for="d in data_rows" :key="d.k">
                            <dt>{{ d.k }}</dt><dd>{{ d.v }}</dd>
                        </template>
                    </dl>
                    <div class="u4-row">
                        <v-select v-model="status_new" :items="status_items" :label="t('immo.finance.prospect.set_status')" density="compact" class="u4-grow" :disabled="!store.can('prospect.write') || !!values.acquisition_id" />
                        <v-btn variant="tonal" :disabled="!status_new || status_new === values.status_code" @click="set_status">{{ t('immo.save') }}</v-btn>
                    </div>
                </section-card>
                <immo-entity-list entity="prospect_units_immo" parent_column="prospect_id" :parent_id="id" :title="t('immo.finance.prospect.units')" embedded :defaults="{ prospect_id: Number(id) }" />
                <section-card :title="t('immo.finance.prospect.processes')" icon="mdi-sitemap-outline" plain>
                    <immo-process-list entity_type="prospect" :entity_id="id" @open="open_process" />
                </section-card>
            </div>

            <prospect-calculator v-if="tab === 'calc'" :prospect="values" @calculated="calc_done" />
            <prospect-diligence v-if="tab === 'diligence'" :prospect_id="id" />
            <prospect-financing v-if="tab === 'financing'" :prospect_id="id" />
            <prospect-closing v-if="tab === 'closing'" :key="values.acquisition_id || 'x'" :prospect="values" @changed="load" />
            <section-card v-if="tab === 'documents'" :title="t('immo.finance.prospect.tab.documents')" icon="mdi-paperclip">
                <immo-attachment-tab kind="documents" entity_type="prospect" :entity_id="id" />
            </section-card>
        </template>

        <immo-entity-dialog v-model="edit_open" entity="prospects_immo" :id="id" :title="t('immo.edit')" @saved="load" />
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import ImmoEntityList from '../../components/immo-entity-list.vue'
import ImmoEntityDialog from '../../components/immo-entity-dialog.vue'
import ImmoAttachmentTab from '../../components/immo-attachment-tab.vue'
import ImmoProcessList from '../../components/processes/immo-process-list.vue'
import FinanceKpi from '../../components/finance/finance-kpi.vue'
import ProspectCalculator from '../../components/finance/prospect-calculator.vue'
import ProspectDiligence from '../../components/finance/prospect-diligence.vue'
import ProspectFinancing from '../../components/finance/prospect-financing.vue'
import ProspectClosing from '../../components/finance/prospect-closing.vue'
import '../../components/finance/finance.css'

const props = defineProps({ id: { type: [String, Number], default: null } })
const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const store = immoStore()

const id = computed(() => props.id ?? route.params.id)
const record = ref(null)
const loading = ref(false)
const missing = ref(false)
const error = ref(null)
const edit_open = ref(false)
const tab = ref(['overview', 'calc', 'diligence', 'financing', 'closing', 'documents'].includes(route.query.tab) ? route.query.tab : 'overview')
const status_new = ref(null)
const calc_count = ref(0)

const tabs = [
    { key: 'overview', icon: 'mdi-home-search-outline' }, { key: 'calc', icon: 'mdi-calculator-variant-outline' }, { key: 'diligence', icon: 'mdi-clipboard-check-outline' },
    { key: 'financing', icon: 'mdi-bank-outline' }, { key: 'closing', icon: 'mdi-home-import-outline' }, { key: 'documents', icon: 'mdi-paperclip' },
]
const values = computed(() => record.value?.values || {})
const subtitle = computed(() => [values.value.street, [values.value.zipcode, values.value.city].filter(Boolean).join(' ')].filter(Boolean).join(', '))
const status_items = computed(() => catItems('prospect_statuses_immo').filter(s => s.value !== 'converted'))
const factor = computed(() => (values.value.asking_price && values.value.rent_net_cold_yearly ? formatNumber(values.value.asking_price / values.value.rent_net_cold_yearly, 1) : ''))
const price_m2 = computed(() => (values.value.asking_price && values.value.living_area_m2 ? formatMoney(values.value.asking_price / values.value.living_area_m2) : ''))
const data_rows = computed(() => {
    const v = values.value
    const l = record.value?.labels || {}
    const rows = [
        [t('immo.finance.acq.f_owner'), l.owner_id], [t('immo.finance.prospect.kind'), l.acquisition_kind_code], [t('immo.finance.prospect.units_count'), v.units_count],
        [t('immo.finance.prospect.offer_deadline'), formatDate(v.deadline_for_offer_on)], [t('immo.finance.prospect.listing'), v.listing_ref], [t('immo.finance.prospect.note'), v.note],
    ]
    return rows.filter(r => r[1] !== null && r[1] !== undefined && r[1] !== '').map(([k, val]) => ({ k, v: val }))
})
const next_hint = computed(() => {
    const s = values.value.status_code
    if (!s) return ''
    if (['converted', 'rejected', 'lost_to_other'].includes(s)) return t(`immo.finance.prospect.next.${s}`)
    if (!calc_count.value && ['idea', 'watching', 'to_view', 'viewed'].includes(s)) return t('immo.finance.prospect.next.calc')
    return t(`immo.finance.prospect.next.${s}`)
})

async function load() {
    loading.value = true
    error.value = null
    missing.value = false
    try {
        record.value = await store.immoCall('entityGet', { entity: 'prospects_immo', id: Number(id.value) })
        status_new.value = values.value.status_code
        const calcs = (record.value.children || []).find(c => c.entity === 'prospect_calcs_immo')
        calc_count.value = calcs?.count || 0
    } catch (e) {
        if (e.isMissing || e.code === 'IMMO_NOT_FOUND') missing.value = true
        else error.value = e
    } finally { loading.value = false }
}
async function set_status() {
    try { await store.immoCall('saveImmoProspect', { prospect: { id: Number(id.value), status_code: status_new.value } }); await load() } catch (e) { store.showError(e) }
}
function calc_done() { calc_count.value = Math.max(calc_count.value, 1) }
function open_process(p) { router.push({ name: 'immo-process', params: { id: String(p.process_id ?? p.id) } }) }

watch(() => route.query.tab, v => { if (v && v !== tab.value) tab.value = v })
watch(tab, v => { if (route.query.tab !== v) router.replace({ query: { ...route.query, tab: v } }) })
watch(id, load)
onMounted(load)
</script>

<style scoped>
.u4-dl { display: grid; grid-template-columns: minmax(8rem, 14rem) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap); margin: 0 0 var(--oserp-gap); }
.u4-dl dt { color: var(--oserp-text-muted); }
.u4-dl dd { margin: 0; overflow-wrap: anywhere; }
@media (max-width: 600px) { .u4-dl { grid-template-columns: 1fr; } .u4-dl dd { margin-bottom: var(--oserp-gap-xs); } }
</style>
