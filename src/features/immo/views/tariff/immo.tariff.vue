<!-- src/features/immo/views/tariff/immo.tariff.vue -->
<!--
    Tarifcheck: alle laufenden Lieferverträge (Strom, Gas, Wasser, Fernwärme …) je Haus mit Ampel. Die Datenbank rechnet (getTariffOverview):
    Grundversorgung, Preis über Referenz, Kündigungsfrist, Preisgarantie, fehlende Angaben. Ein Klick öffnet den Vertrag mit Vergleich.
    Der Bildschirm lädt mit EINEM immoBatch (Übersicht, Häuser, Eigentümer).
-->
<template>
    <div class="tf">
        <page-header :title="t('immo.tariff.title')" :subtitle="t('immo.tariff.subtitle')">
            <template #actions>
                <v-btn class="tf-labelled" variant="text" size="small" prepend-icon="mdi-refresh" :loading="loading" @click="load">{{ t('immo.refresh') }}</v-btn>
                <v-btn class="tf-labelled" variant="tonal" size="small" prepend-icon="mdi-file-import-outline" :to="{ name: 'immo-documents' }" data-test="from-invoice">{{ t('immo.tariff.from_invoice') }}</v-btn>
                <v-btn v-if="store.can('contract.write')" class="tf-labelled" color="primary" variant="flat" size="small" prepend-icon="mdi-plus" data-test="new-contract" @click="dialog = true">{{ t('immo.tariff.new_contract') }}</v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="loading && !loaded" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <v-alert v-else-if="missing" type="info" variant="tonal" icon="mdi-timer-sand">{{ t('immo.tariff.missing') }}</v-alert>

        <template v-else-if="loaded">
            <!-- Einstieg ohne Verträge -->
            <section-card v-if="!contracts.length" :title="t('immo.tariff.empty_title')" icon="mdi-flash-outline" data-test="tariff-empty">
                <p>{{ t('immo.tariff.empty_text') }}</p>
                <div class="tf-actions">
                    <v-btn v-if="store.can('contract.write')" class="tf-labelled" color="primary" variant="flat" prepend-icon="mdi-plus" @click="dialog = true">{{ t('immo.tariff.new_contract') }}</v-btn>
                    <v-btn class="tf-labelled" variant="tonal" prepend-icon="mdi-file-import-outline" :to="{ name: 'immo-documents' }">{{ t('immo.tariff.from_invoice') }}</v-btn>
                </div>
            </section-card>

            <template v-else>
                <section-card :title="t('immo.tariff.summary')" icon="mdi-traffic-light-outline" data-test="tariff-summary">
                    <div class="tf-sum">
                        <v-chip v-for="a in ['red', 'yellow', 'green', 'grey']" :key="a" :color="AMPEL[a].color" variant="tonal" :prepend-icon="AMPEL[a].icon" :data-sum="a">
                            {{ t(`immo.tariff.sum.${a}`, { n: data.ampel?.[a] || 0 }) }}
                        </v-chip>
                    </div>
                    <p v-if="Number(data.saving_year_total) > 0" class="tf-sum__saving">{{ t('immo.tariff.saving_total', { saving: formatMoney(data.saving_year_total) }) }}</p>
                    <p class="tf-muted">{{ t('immo.tariff.saving_help') }}</p>
                    <div class="tf-filter">
                        <v-chip-group v-model="medium" selected-class="text-primary" mandatory>
                            <v-chip value="" filter variant="outlined">{{ t('immo.tariff.filter_all') }}</v-chip>
                            <v-chip v-for="m in media" :key="m" :value="m" filter variant="outlined" :prepend-icon="mediumIcon(m)">{{ catLabel('media_immo', m) }}</v-chip>
                        </v-chip-group>
                        <v-switch v-model="only_warnings" color="primary" hide-details density="compact" :label="t('immo.tariff.only_warnings')" data-test="only-warnings" />
                    </div>
                </section-card>

                <p v-if="!shown.length" class="tf-muted">{{ t('immo.tariff.nothing_shown') }}</p>

                <section-card v-for="g in groups" :key="g.key" :title="g.title" icon="mdi-home-city-outline" :data-group="g.key">
                    <template v-if="g.owner" #actions><span class="tf-muted">{{ g.owner }}</span></template>
                    <ul class="tf-list">
                        <li v-for="c in g.items" :key="c.contract_id">
                            <router-link :to="{ name: 'immo-supply-contract', params: { id: String(c.contract_id) } }" class="tf-row" :class="`tf-row--${c.ampel}`" :data-contract="c.contract_id" :data-ampel="c.ampel">
                                <div class="tf-row__head">
                                    <v-icon :icon="mediumIcon(c.medium_code)" />
                                    <div class="tf-row__title">
                                        <strong>{{ c.supplier_name || t('immo.tariff.no_supplier') }}</strong>
                                        <span class="tf-muted">{{ [catLabel('media_immo', c.medium_code), c.tariff_name, c.tariff_type_code ? catLabel('tariff_types_immo', c.tariff_type_code) : ''].filter(Boolean).join(' · ') }}</span>
                                    </div>
                                    <tariff-ampel :ampel="c.ampel" />
                                </div>
                                <div v-if="marks(c).length" class="tf-row__marks">
                                    <v-chip v-for="m in marks(c)" :key="m.key" size="x-small" variant="outlined" :color="m.color">{{ t(`immo.tariff.mark.${m.key}`) }}</v-chip>
                                </div>
                                <div v-if="c.effective_price === null || c.effective_price === undefined" class="tf-row__enter" data-test="enter-price"><v-icon icon="mdi-pencil-plus-outline" size="small" />{{ t('immo.tariff.enter_price') }}<v-icon icon="mdi-chevron-right" size="small" /></div>
                                <dl class="tf-row__facts">
                                    <div><dt>{{ t('immo.tariff.col.consumption') }}</dt><dd>{{ consumption(c) }}</dd></div>
                                    <div><dt>{{ t('immo.tariff.col.annual_cost') }}</dt><dd>{{ c.annual_cost !== null && c.annual_cost !== undefined ? formatMoney(c.annual_cost) : '–' }}</dd></div>
                                    <div><dt>{{ t('immo.tariff.col.price') }}</dt><dd>{{ price(c) }}</dd></div>
                                    <div v-if="c.energy_price" data-test="work-price"><dt>{{ t('immo.tariff.col.work_price') }}</dt><dd>{{ price_text(c.energy_price) }}</dd></div>
                                    <div v-if="c.base_price !== null && c.base_price !== undefined" data-test="base-price"><dt>{{ t('immo.tariff.col.base_price') }}</dt><dd>{{ price_text({ amount: c.base_price, per_interval_code: c.base_price_interval }) }}</dd></div>
                                    <div><dt>{{ t('immo.tariff.col.saving') }}</dt><dd :class="{ 'tf-bad': Number(c.saving_year) > 0 && c.ampel === 'red' }">{{ Number(c.saving_year) > 0 ? formatMoney(c.saving_year) : '–' }}</dd></div>
                                    <div><dt>{{ t('immo.tariff.col.notice') }}</dt><dd>{{ notice(c) }}</dd></div>
                                </dl>
                            </router-link>
                        </li>
                    </ul>
                </section-card>
            </template>
        </template>

        <tariff-contract-dialog v-model="dialog" @saved="onCreated" />
    </div>
</template>

<script setup>
import '../../components/tariff/tariff.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { unitSymbol } from '../../components/meters/useMeters.js'
import { AMPEL, mediumIcon, priceText, rowMarks } from '../../components/tariff/useTariff.js'
import TariffAmpel from '../../components/tariff/tariff-ampel.vue'
import TariffContractDialog from '../../components/tariff/tariff-contract-dialog.vue'

const { t } = useI18n()
const router = useRouter()
const store = immoStore()

const loading = ref(false)
const loaded = ref(false)
const error = ref(null)
const missing = ref(false)
const data = ref({})
const buildings = ref({})
const owners = ref({})
const dialog = ref(false)
const medium = ref('')
const only_warnings = ref(false)

async function load() {
    loading.value = true; error.value = null; missing.value = false
    try {
        const [ov, bl, ow] = await store.immoBatch([
            { fn: 'getTariffOverview', payload: store.owner_id ? { owner_id: Number(store.owner_id) } : {} },
            { fn: 'entityList', payload: { entity: 'buildings_immo', limit: 500 } },
            { fn: 'entityList', payload: { entity: 'owners_immo', limit: 200 } },
        ])
        data.value = ov || {}
        buildings.value = Object.fromEntries((bl?.rows || []).map(r => [r.key, r.label]))
        owners.value = Object.fromEntries((ow?.rows || []).map(r => [r.key, r.label]))
        loaded.value = true
    } catch (e) {
        if (e.isMissing) missing.value = true
        else error.value = e
    } finally {
        loading.value = false
    }
}
onMounted(load)
watch(() => store.owner_id, load)

const contracts = computed(() => data.value.contracts || [])
const media = computed(() => [...new Set(contracts.value.map(c => c.medium_code))])
const shown = computed(() => contracts.value.filter(c => (!medium.value || c.medium_code === medium.value) && (!only_warnings.value || ['red', 'yellow'].includes(c.ampel))))
const groups = computed(() => {
    const map = new Map()
    for (const c of shown.value) {
        const key = c.building_id ? `b${c.building_id}` : 'none'
        if (!map.has(key)) map.set(key, { key, title: c.building_id ? (buildings.value[c.building_id] || t('immo.tariff.house', { id: c.building_id })) : t('immo.tariff.no_house'), owner: owners.value[c.owner_id] || '', items: [] })
        map.get(key).items.push(c)
    }
    return [...map.values()]
})

const marks = (c) => rowMarks(c.flags)
const consumption = (c) => {
    if (c.annual_quantity === null || c.annual_quantity === undefined) return '–'
    const est = ['expected', 'projected'].includes(c.quantity_basis)
    return `${formatNumber(c.annual_quantity, 0)} ${unitSymbol(c.unit_code)}${est ? ' ' + t('immo.tariff.estimated') : ''}`
}
const price_text = (p) => priceText(p, unitSymbol, (c) => t(`immo.tariff.per_interval.${c}`), t('immo.tariff.detail.per'))
const ct = (v) => `${formatNumber(Number(v) * 100, 2)} ct`
const price = (c) => {
    if (c.effective_price === null || c.effective_price === undefined) return '–'
    return c.reference_value ? t('immo.tariff.price_vs_ref', { price: ct(c.effective_price), ref: ct(c.reference_value) }) : ct(c.effective_price)
}
const notice = (c) => {
    const n = c.notice_summary || c
    c = { next_notice_on: n.next_notice_on ?? c.next_notice_on, window_state: n.window_state ?? c.window_state, earliest_switch_on: n.earliest_switch_on ?? c.earliest_switch_on }
    if (c.next_notice_on) return t('immo.tariff.notice_until', { date: formatDate(c.next_notice_on) })
    if (c.window_state === 'anytime' && c.earliest_switch_on) return t('immo.tariff.notice_anytime', { date: formatDate(c.earliest_switch_on) })
    if (c.window_state === 'expires') return t('immo.tariff.notice_expires')
    return '–'
}

function onCreated(id) {
    if (id) router.push({ name: 'immo-supply-contract', params: { id: String(id) } })
    else load()
}
</script>

<style scoped>
.tf { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.tf-muted { color: var(--oserp-text-muted); }
.tf-actions { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap); }
.tf-sum { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
.tf-sum__saving { margin: var(--oserp-gap) 0 var(--oserp-gap-xs); font-weight: var(--oserp-section-title-weight); }
.tf-filter { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: var(--oserp-gap); margin-top: var(--oserp-gap); }
.tf-list { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: var(--oserp-gap); }
.tf-row { display: block; color: inherit; text-decoration: none; border: 1px solid var(--oserp-border); border-left-width: 4px; border-radius: var(--oserp-radius); padding: var(--oserp-gap); background: var(--oserp-surface); }
.tf-row:hover { background: var(--oserp-primary-faint); }
.tf-row--red { border-left-color: rgb(var(--v-theme-error)); }
.tf-row--yellow { border-left-color: rgb(var(--v-theme-warning)); }
.tf-row--green { border-left-color: rgb(var(--v-theme-success)); }
.tf-row--grey { border-left-color: var(--oserp-border); }
.tf-row__head { display: flex; align-items: center; gap: var(--oserp-gap); }
.tf-row__title { flex: 1; min-width: 0; display: flex; flex-direction: column; overflow-wrap: anywhere; }
.tf-row__marks { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-top: var(--oserp-gap-sm); }
.tf-row__enter { display: inline-flex; align-items: center; gap: var(--oserp-gap-xs); margin-top: var(--oserp-gap-sm); color: var(--oserp-primary); font-weight: 600; font-size: 0.9rem; }
.tf-row__facts { display: grid; grid-template-columns: repeat(auto-fit, minmax(9.5rem, 1fr)); gap: var(--oserp-gap-sm) var(--oserp-gap); margin: var(--oserp-gap) 0 0; }
.tf-row__facts dt { color: var(--oserp-text-muted); font-size: 0.8rem; }
.tf-row__facts dd { margin: 0; overflow-wrap: anywhere; }
.tf-bad { color: rgb(var(--v-theme-error)); font-weight: var(--oserp-section-title-weight); }
</style>
