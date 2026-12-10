<!-- src/features/immo/views/tariff/immo.supply-contract.vue -->
<!--
    Liefervertrag (Strom, Gas, Wasser, Fernwärme …): Ergebnis des Tarifchecks in Sätzen, Preisstände mit Verlauf, Verbrauch, „Jetzt vergleichen“
    mit Portal-Links und Wechsel, Belege. Route immo-supply-contract (/:id), Reiter über ?tab=.
    Der Bildschirm lädt mit EINEM immoBatch (Vertrag und Tarifcheck ohne Speichern). Fehlt das Recht zum Prüfen, erscheint der Vertrag ohne Prüfergebnis.
-->
<template>
    <div class="tf">
        <v-progress-linear v-if="loading && !contract" indeterminate />
        <v-alert v-else-if="not_found" type="warning" variant="tonal">{{ t('immo.tariff.detail.not_found') }}</v-alert>
        <v-alert v-else-if="missing" type="info" variant="tonal" icon="mdi-timer-sand">{{ t('immo.tariff.missing') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>

        <template v-else-if="contract">
            <page-header :title="heading" :subtitle="subtitle" :back-to="{ name: 'immo-tariff' }">
                <tariff-ampel v-if="check" :ampel="check.ampel" />
                <v-chip v-if="contract.valid_to" size="small" variant="tonal" color="warning">{{ t('immo.tariff.detail.ends', { date: formatDate(contract.valid_to) }) }}</v-chip>
                <template #actions>
                    <v-btn v-if="check" class="tf-labelled" color="primary" variant="flat" size="small" prepend-icon="mdi-scale-balance" data-test="to-compare" @click="tab = 'compare'">{{ t('immo.tariff.detail.compare_now') }}</v-btn>
                    <v-btn v-if="store.can('contract.write')" class="tf-labelled" variant="tonal" size="small" prepend-icon="mdi-pencil-outline" data-test="edit-contract" @click="edit_open = true">{{ t('immo.edit') }}</v-btn>
                </template>
            </page-header>

            <v-tabs v-model="tab" show-arrows density="comfortable">
                <v-tab v-for="x in tabs" :key="x.key" :value="x.key" :prepend-icon="x.icon" class="tf-labelled" :data-tab="x.key">{{ x.title }}</v-tab>
            </v-tabs>

            <v-window v-model="tab" :touch="false" class="tf-window">
                <!-- Übersicht -->
                <v-window-item value="overview">
                    <div class="tf-stack">
                        <section-card v-if="check" :title="t('immo.tariff.detail.result')" icon="mdi-traffic-light-outline">
                            <template #actions>
                                <v-btn v-if="store.can('contract.write')" class="tf-labelled" size="small" variant="tonal" prepend-icon="mdi-refresh" :loading="checking" data-test="recheck" @click="recheck">{{ t('immo.tariff.detail.recheck') }}</v-btn>
                            </template>
                            <tariff-check-panel :check="check" :contract="contract" />
                            <p v-if="last_check" class="tf-muted tf-last">{{ t('immo.tariff.detail.last_check', { date: formatDate(last_check.verified_on) }) }}</p>
                        </section-card>
                        <v-alert v-else type="info" variant="tonal" density="compact">{{ t('immo.tariff.detail.no_check_right') }}</v-alert>

                        <section-card :title="t('immo.tariff.detail.master')" icon="mdi-file-sign">
                            <dl class="tf-facts">
                                <template v-for="f in facts" :key="f.label"><dt>{{ f.label }}</dt><dd>{{ f.value }}</dd></template>
                                <dt>{{ t('immo.tariff.detail.points') }}</dt>
                                <dd>
                                    <span v-if="!points.length" class="tf-muted">{{ t('immo.tariff.detail.no_points') }}</span>
                                    <ul v-else class="tf-points">
                                        <li v-for="p in points" :key="p.id"><router-link :to="{ name: 'immo-meter-point', params: { id: String(p.meter_point_id) } }">{{ p.name }}</router-link><span v-if="p.valid_to" class="tf-muted"> · {{ t('immo.tariff.detail.ends', { date: formatDate(p.valid_to) }) }}</span></li>
                                    </ul>
                                </dd>
                            </dl>
                            <v-alert v-if="!supplier_set || !has_price" type="info" variant="tonal" density="compact" class="mt-3" data-test="missing-hint">
                                {{ t('immo.tariff.detail.missing_hint') }}
                                <template #append>
                                    <v-btn v-if="store.can('contract.write')" size="small" variant="text" @click="!supplier_set ? (edit_open = true) : (price_open = true)">{{ t('immo.tariff.detail.fill_in') }}</v-btn>
                                    <v-btn size="small" variant="text" :to="{ name: 'immo-documents' }">{{ t('immo.tariff.from_invoice') }}</v-btn>
                                </template>
                            </v-alert>
                        </section-card>
                    </div>
                </v-window-item>

                <!-- Preise -->
                <v-window-item value="prices">
                    <section-card :title="t('immo.tariff.detail.prices')" icon="mdi-cash-multiple">
                        <template #actions>
                            <v-btn v-if="store.can('contract.write')" class="tf-labelled" size="small" color="primary" variant="flat" prepend-icon="mdi-plus" data-test="new-price" @click="open_price(null)">{{ t('immo.tariff.detail.new_price') }}</v-btn>
                        </template>
                        <p class="tf-muted">{{ t('immo.tariff.detail.prices_help') }}</p>
                        <div v-if="!prices.length" class="tf-empty"><v-icon icon="mdi-cash-remove" size="large" /><p>{{ t('immo.tariff.detail.no_prices') }}</p></div>
                        <div v-else class="tf-tablewrap">
                            <table class="tf-table" data-test="price-table">
                                <thead><tr><th>{{ t('immo.tariff.detail.kind') }}</th><th class="tf-r">{{ t('immo.tariff.detail.price') }}</th><th>{{ t('immo.tariff.detail.valid') }}</th><th /></tr></thead>
                                <tbody>
                                    <tr v-for="p in prices" :key="p.id" :class="{ 'tf-table__now': current_ids.has(p.id) }">
                                        <td>{{ catLabel('price_kinds_immo', p.price_kind_code) }}<small v-if="p.register_type_code" class="tf-muted"> · {{ catLabel('register_types_immo', p.register_type_code) }}</small></td>
                                        <td class="tf-r">{{ price_text(p) }}<small v-if="p.is_gross === false" class="tf-muted"> {{ t('immo.tariff.detail.net') }}</small></td>
                                        <td>{{ formatDate(p.valid_from) }} – {{ p.valid_to ? formatDate(p.valid_to) : t('immo.tariff.detail.open_end') }}<v-chip v-if="current_ids.has(p.id)" size="x-small" color="success" variant="tonal" class="ml-2">{{ t('immo.tariff.detail.current') }}</v-chip></td>
                                        <td class="tf-r"><v-btn v-if="store.can('contract.write')" icon="mdi-pencil-outline" size="small" variant="text" :aria-label="t('immo.edit')" @click="open_price(p)" /></td>
                                    </tr>
                                </tbody>
                            </table>
                        </div>
                    </section-card>
                    <section-card v-if="switches.length" :title="t('immo.tariff.detail.switches')" icon="mdi-swap-horizontal" class="tf-gap">
                        <ul class="tf-points">
                            <li v-for="w in switches" :key="w.id">
                                {{ t('immo.tariff.detail.switch_line', { date: formatDate(w.switch_date) }) }}
                                <router-link v-if="w.to_contract_id && w.to_contract_id !== Number(id)" :to="{ name: 'immo-supply-contract', params: { id: String(w.to_contract_id) } }">{{ t('immo.tariff.detail.to_new') }}</router-link>
                                <router-link v-else-if="w.from_contract_id && w.from_contract_id !== Number(id)" :to="{ name: 'immo-supply-contract', params: { id: String(w.from_contract_id) } }">{{ t('immo.tariff.detail.to_old') }}</router-link>
                            </li>
                        </ul>
                    </section-card>
                </v-window-item>

                <!-- Verbrauch -->
                <v-window-item value="usage">
                    <section-card :title="t('immo.tariff.detail.usage')" icon="mdi-chart-bar">
                        <p class="tf-muted">{{ t('immo.tariff.detail.usage_help') }}</p>
                        <div v-if="!usage_points.length" class="tf-empty"><v-icon icon="mdi-counter" size="large" /><p>{{ t('immo.tariff.detail.no_points') }}</p></div>
                        <div v-for="p in usage_points" :key="p.id" class="tf-usage">
                            <h3 class="tf-h3">{{ p.name }}</h3>
                            <immo-meter-consumption :point_id="String(p.meter_point_id)" :unit="unit_symbol" />
                        </div>
                    </section-card>
                </v-window-item>

                <!-- Vergleichen -->
                <v-window-item value="compare">
                    <tariff-compare v-if="check" :contract_id="id" :check="check" :contract="contract" @switched="onSwitched" />
                    <v-alert v-else type="info" variant="tonal" density="compact">{{ t('immo.tariff.detail.no_check_right') }}</v-alert>
                </v-window-item>

                <!-- Belege -->
                <v-window-item value="docs">
                    <section-card :title="t('immo.tariff.detail.docs')" icon="mdi-paperclip">
                        <immo-attachment-tab kind="documents" entity_type="supply_contract" :entity_id="id" />
                    </section-card>
                </v-window-item>
            </v-window>

            <tariff-contract-dialog v-model="edit_open" :contract="contract" @saved="load" />
            <tariff-price-dialog v-model="price_open" :contract_id="id" :price="price_edit" :unit_code="check?.quantity?.unit_code || ''" @saved="load" />
        </template>
    </div>
</template>

<script setup>
import '../../components/tariff/tariff.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { unitSymbol } from '../../components/meters/useMeters.js'
import { priceText } from '../../components/tariff/useTariff.js'
import ImmoAttachmentTab from '../../components/immo-attachment-tab.vue'
import ImmoMeterConsumption from '../../components/meters/immo-meter-consumption.vue'
import TariffAmpel from '../../components/tariff/tariff-ampel.vue'
import TariffCheckPanel from '../../components/tariff/tariff-check-panel.vue'
import TariffCompare from '../../components/tariff/tariff-compare.vue'
import TariffContractDialog from '../../components/tariff/tariff-contract-dialog.vue'
import TariffPriceDialog from '../../components/tariff/tariff-price-dialog.vue'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const store = immoStore()

const id = computed(() => String(route.params.id))
const loading = ref(false)
const error = ref(null)
const not_found = ref(false)
const missing = ref(false)
const data = ref(null)
const check = ref(null)
const checking = ref(false)
const edit_open = ref(false)
const price_open = ref(false)
const price_edit = ref(null)
const tab = ref(route.query.tab || 'overview')

const contract = computed(() => data.value?.contract || null)
const points = computed(() => data.value?.points || [])
const prices = computed(() => (data.value?.prices || []).slice().sort((a, b) => String(b.valid_from).localeCompare(String(a.valid_from)) || String(a.price_kind_code).localeCompare(String(b.price_kind_code))))
const current_ids = computed(() => new Set((data.value?.current_prices || []).map(p => p.id)))
const switches = computed(() => data.value?.switches || [])
const last_check = computed(() => data.value?.last_check || null)
const supplier_set = computed(() => !!contract.value?.supplier_party_id)
const has_price = computed(() => (data.value?.current_prices || []).some(p => p.price_kind_code === 'work_price'))
const usage_points = computed(() => points.value.filter(p => !p.valid_to || p.valid_to >= new Date().toISOString().slice(0, 10)).slice(0, 4))
const unit_symbol = computed(() => unitSymbol(check.value?.quantity?.unit_code))

const heading = computed(() => contract.value.supplier_name || contract.value.title || t('immo.tariff.no_supplier'))
const subtitle = computed(() => [catLabel('media_immo', contract.value.medium_code), contract.value.tariff_name, contract.value.tariff_type_code ? catLabel('tariff_types_immo', contract.value.tariff_type_code) : ''].filter(Boolean).join(' · '))
const tabs = computed(() => [
    { key: 'overview', title: t('immo.tariff.detail.tab_overview'), icon: 'mdi-traffic-light-outline' },
    { key: 'prices', title: t('immo.tariff.detail.tab_prices'), icon: 'mdi-cash-multiple' },
    { key: 'usage', title: t('immo.tariff.detail.tab_usage'), icon: 'mdi-chart-bar' },
    { key: 'compare', title: t('immo.tariff.detail.tab_compare'), icon: 'mdi-scale-balance' },
    { key: 'docs', title: t('immo.tariff.detail.tab_docs'), icon: 'mdi-paperclip' },
])
const facts = computed(() => {
    const c = contract.value
    const row = (label, value) => ({ label, value: value || '–' })
    return [
        row(t('immo.tariff.form.supplier'), c.supplier_name),
        row(t('immo.tariff.form.tariff_name'), c.tariff_name),
        row(t('immo.tariff.form.tariff_type'), c.tariff_type_code ? catLabel('tariff_types_immo', c.tariff_type_code) : ''),
        row(t('immo.tariff.form.customer_no'), c.customer_no),
        row(t('immo.tariff.form.valid_from'), c.valid_from ? formatDate(c.valid_from) : ''),
        row(t('immo.tariff.form.valid_to'), c.valid_to ? formatDate(c.valid_to) : ''),
        row(t('immo.tariff.form.zipcode'), c.supply_zipcode),
        row(t('immo.tariff.form.price_guarantee_until'), c.price_guarantee_until ? formatDate(c.price_guarantee_until) : ''),
        row(t('immo.tariff.form.prepayment_amount'), c.prepayment_amount !== null && c.prepayment_amount !== undefined ? `${formatMoney(c.prepayment_amount)} ${c.prepayment_interval_code ? catLabel('billing_intervals_immo', c.prepayment_interval_code).toLowerCase() : ''}`.trim() : ''),
    ]
})
const price_text = (p) => priceText(p, unitSymbol, (c) => t(`immo.tariff.per_interval.${c}`), t('immo.tariff.detail.per'))

async function load() {
    loading.value = true; error.value = null; not_found.value = false; missing.value = false
    const payload = { contract_id: Number(id.value) }
    try {
        let res
        try {
            res = await store.immoBatch([{ fn: 'getSupplyContract', payload }, { fn: 'checkTariff', payload: { ...payload, persist: false } }])
        } catch (e) {
            if (e.code !== 'IMMO_FORBIDDEN' && !e.isMissing) throw e
            res = [await store.immoCall('getSupplyContract', payload), null]
        }
        data.value = res[0]
        check.value = res[1]
    } catch (e) {
        if (e.code === 'IMMO_NOT_FOUND') not_found.value = true
        else if (e.isMissing) missing.value = true
        else error.value = e
    } finally {
        loading.value = false
    }
}
onMounted(load)
watch(id, () => { data.value = null; check.value = null; load() })
watch(() => route.query.tab, v => { if (v && v !== tab.value) tab.value = v })
watch(tab, v => { if (route.query.tab !== v) router.replace({ name: 'immo-supply-contract', params: { id: id.value }, query: { ...route.query, tab: v } }) })

async function recheck() {
    checking.value = true
    try {
        await store.immoCall('checkTariff', { contract_id: Number(id.value), persist: true }, { toast: true })
        await load()
    } catch { /* Meldung kam als Einblendung */ } finally {
        checking.value = false
    }
}
function open_price(p) { price_edit.value = p; price_open.value = true }
function onSwitched(new_id) {
    if (new_id) router.push({ name: 'immo-supply-contract', params: { id: String(new_id) }, query: { tab: 'overview' } })
    else load()
}
</script>

<style scoped>
.tf { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.tf-muted { color: var(--oserp-text-muted); }
.tf-window { padding-top: var(--oserp-gap-lg); }
.tf-stack { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.tf-gap { margin-top: var(--oserp-gap-lg); }
.tf-last { margin: var(--oserp-gap) 0 0; }
.tf-facts { display: grid; grid-template-columns: minmax(8rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0; }
.tf-facts dt { color: var(--oserp-text-muted); }
.tf-facts dd { margin: 0; overflow-wrap: anywhere; }
.tf-points { list-style: none; padding: 0; margin: 0; }
.tf-empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
.tf-tablewrap { overflow-x: auto; }
.tf-table { width: 100%; border-collapse: collapse; }
.tf-table th, .tf-table td { text-align: left; padding: var(--oserp-gap-sm); border-bottom: 1px solid var(--oserp-border-soft); vertical-align: middle; }
.tf-table th { color: var(--oserp-text-muted); font-weight: 500; font-size: 0.85rem; }
.tf-table .tf-r { text-align: right; white-space: nowrap; }
.tf-table__now { background: var(--oserp-primary-faint); }
.tf-h3 { font-size: 1rem; font-weight: var(--oserp-section-title-weight); margin: var(--oserp-gap) 0 var(--oserp-gap-xs); }
@media (max-width: 600px) { .tf-facts { grid-template-columns: 1fr; } .tf-facts dd { margin-bottom: var(--oserp-gap-sm); } }
</style>
