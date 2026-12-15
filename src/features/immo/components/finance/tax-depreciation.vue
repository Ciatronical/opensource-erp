<!-- src/features/immo/components/finance/tax-depreciation.vue -->
<!-- Abschreibung (AfA) je Eigentümer und Jahr: Stränge mit Satz und Betrag, Strang anlegen, Jahr festschreiben -->
<template>
    <div class="u4-stack">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <div v-if="data && !data.lines.length && !loading" class="u4-empty">
            <v-icon size="x-large">mdi-chart-line-variant</v-icon>
            <p>{{ t('immo.finance.dep.empty') }}</p>
            <p class="u4-small">{{ t('immo.finance.dep.empty_hint') }}</p>
        </div>
        <div v-else-if="data" class="u4-table-wrap">
            <table class="u4-table">
                <thead>
                    <tr>
                        <th>{{ t('immo.finance.dep.line') }}</th><th>{{ t('immo.finance.dep.method') }}</th><th class="u4-num">{{ t('immo.finance.dep.base') }}</th><th class="u4-num">{{ t('immo.finance.dep.rate') }}</th>
                        <th class="u4-num">{{ t('immo.finance.dep.months') }}</th><th class="u4-num">{{ t('immo.finance.dep.amount') }}</th><th>{{ t('immo.finance.dep.state') }}</th>
                    </tr>
                </thead>
                <tbody>
                    <tr v-for="l in data.lines" :key="l.base_id">
                        <td>{{ l.label }}<div v-for="w in [...(l.warnings || []), ...(l.findings || [])]" :key="w.code" class="u4-small u4-muted">{{ w.text || w.code }}</div></td>
                        <td>{{ catLabel('depreciation_methods_immo', l.method_code) }}</td>
                        <td class="u4-num">{{ formatMoney(l.base_amount) }}</td>
                        <td class="u4-num">{{ formatPercent(l.rate_pct) }}<span v-if="l.rate_source === 'rule'" class="u4-small u4-muted"> {{ t('immo.finance.dep.by_rule') }}</span></td>
                        <td class="u4-num">{{ l.months }}</td>
                        <td class="u4-num">{{ formatMoney(l.amount) }}</td>
                        <td><v-icon :icon="l.locked ? 'mdi-lock-outline' : 'mdi-pencil-outline'" size="small" /> {{ t(l.locked ? 'immo.finance.dep.locked' : 'immo.finance.dep.computed') }}</td>
                    </tr>
                </tbody>
                <tfoot><tr><th colspan="5">{{ t('immo.finance.dep.total') }}</th><th class="u4-num">{{ formatMoney(data.total) }}</th><th /></tr></tfoot>
            </table>
        </div>
        <div class="u4-row u4-row--end">
            <v-btn class="u4-labelled" variant="tonal" size="small" prepend-icon="mdi-plus" :disabled="!store.can('finance.write')" @click="open_base">{{ t('immo.finance.dep.add') }}</v-btn>
            <v-btn class="u4-labelled" variant="tonal" size="small" prepend-icon="mdi-lock-check-outline" :disabled="!data?.lines?.length || !store.can('finance.admin')" @click="lock_open = true">{{ t('immo.finance.dep.lock') }}</v-btn>
        </div>
        <p class="u4-note u4-note--legal">{{ t('immo.finance.dep.legal') }}</p>

        <v-dialog v-model="base_open" max-width="560" :fullscreen="display.xs.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.dep.add') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="base_open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <p class="u4-small u4-muted">{{ t('immo.finance.dep.add_hint') }}</p>
                    <v-select v-model="base.acquisition_id" :items="acq_items" :label="t('immo.finance.dep.acquisition')" @update:model-value="pick_acquisition" />
                    <v-text-field v-model="base.label" :label="t('immo.finance.dep.line')" />
                    <div class="u4-fields">
                        <v-select v-model="base.method_code" :items="method_items" :label="t('immo.finance.dep.method')" />
                        <v-select v-model="base.asset_type_code" :items="type_items" :label="t('immo.finance.dep.asset_type')" />
                        <v-text-field v-model="base.base_amount" type="number" min="0" :label="t('immo.finance.dep.base')" suffix="€" />
                        <v-text-field v-model="base.start_date" type="date" :label="t('immo.finance.dep.start')" />
                        <v-text-field v-model="base.completion_year" type="number" :label="t('immo.finance.dep.completion_year')" />
                    </div>
                    <v-alert v-if="base_error" type="error" variant="tonal" density="compact">{{ store.errorText(base_error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="base_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!base.label || !base.base_amount || !base.start_date" @click="save_base">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="lock_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.dep.lock') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="lock_open = false" /></v-card-title>
                <v-card-text>{{ t('immo.finance.dep.lock_text', { year }) }}</v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="lock_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" @click="lock">{{ t('immo.finance.dep.lock') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { compact, num } from './finance-util.js'
import './finance.css'

const props = defineProps({ owner_id: { type: Number, default: null }, year: { type: Number, required: true } })
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const data = ref(null)
const loading = ref(false)
const error = ref(null)
const base_open = ref(false)
const lock_open = ref(false)
const base_error = ref(null)
const acquisitions = ref([])
const base = reactive({ acquisition_id: null, label: '', method_code: 'linear_7_4', asset_type_code: 'building', base_amount: '', start_date: '', completion_year: '' })
const acq_items = computed(() => acquisitions.value.map(a => ({ value: a.id, title: a.title || `#${a.id}` })))
const method_items = computed(() => catItems('depreciation_methods_immo'))
const type_items = computed(() => catItems('depreciation_asset_types_immo'))

async function load() {
    if (!props.owner_id) { data.value = null; return }
    loading.value = true
    error.value = null
    try { data.value = (await store.immoCall('getImmoDepreciation', { entity_type: 'owner', entity_id: props.owner_id, year: props.year })).depreciation } catch (e) { error.value = e } finally { loading.value = false }
}
async function open_base() {
    Object.assign(base, { acquisition_id: null, label: '', base_amount: '', start_date: '', completion_year: '' })
    base_error.value = null
    base_open.value = true
    try { acquisitions.value = (await store.immoCall('getImmoAcquisitions', { owner_id: props.owner_id })).acquisitions || [] } catch { acquisitions.value = [] }
}
// Gebäudeanteil samt Nebenkosten kommt aus der Datenbank (Anschaffungskosten laut Kaufpreisaufteilung)
async function pick_acquisition(id) {
    const a = acquisitions.value.find(x => x.id === id)
    if (!a) return
    base.label = a.title || ''
    base.start_date = a.transfer_date || a.deed_date || ''
    try {
        const res = await store.immoCall('getImmoAcquisition', { acquisition_id: id })
        base.base_amount = res.basis?.split?.building ?? ''
        const b = (res.objects || []).find(o => o.building_id)
        base.building_id = b?.building_id
    } catch { /* Betrag bleibt leer */ }
}
async function save_base() {
    base_error.value = null
    try {
        await store.immoCall('saveImmoDepreciationBase', { base: compact({
            owner_id: props.owner_id, acquisition_id: base.acquisition_id, building_id: base.building_id, label: base.label, asset_type_code: base.asset_type_code, method_code: base.method_code,
            base_amount: num(base.base_amount), start_date: base.start_date, completion_year: num(base.completion_year), valid_from: base.start_date,
        }) })
        base_open.value = false
        await load()
    } catch (e) { base_error.value = e }
}
async function lock() {
    lock_open.value = false
    try { await store.immoCall('runImmoDepreciation', { owner_id: props.owner_id, tax_year: props.year, lock: true }); await load() } catch (e) { store.showError(e) }
}
watch(() => [props.owner_id, props.year], load, { immediate: true })
</script>
