<!-- src/features/immo/components/finance/prospect-closing.vue -->
<!--
    Abschluss: Vollzugsprüfung, Kaufpreisaufteilung (Grund/Gebäude) und Überführung in den Bestand.
    Die Überführung legt Grundstück, Haus, Einheiten, Eigentum und Erwerb an (ein Aufruf) und meldet sich am Vorgang "Haus kaufen" zurück.
-->
<template>
    <div class="u4-stack">
        <!-- Vor der Überführung -->
        <template v-if="!acquisition_id">
            <section-card :title="t('immo.finance.close.convert')" icon="mdi-home-import-outline">
                <p>{{ t('immo.finance.close.convert_text') }}</p>
                <ul class="u4-close-list">
                    <li>{{ t('immo.finance.close.creates_1') }}</li>
                    <li>{{ t('immo.finance.close.creates_2') }}</li>
                    <li>{{ t('immo.finance.close.creates_3') }}</li>
                    <li>{{ t('immo.finance.close.creates_4') }}</li>
                </ul>
                <v-alert v-if="!prospect.owner_id" type="warning" variant="tonal" density="compact">{{ t('immo.finance.close.need_owner') }}</v-alert>
                <div class="u4-fields">
                    <v-text-field v-model="deed_date" type="date" :label="t('immo.finance.close.deed_date')" />
                    <v-text-field v-model="transfer_date" type="date" :label="t('immo.finance.close.transfer_date')" :hint="t('immo.finance.close.transfer_hint')" persistent-hint />
                    <v-select v-model="building_type_code" :items="building_types" :label="t('immo.finance.close.building_type')" clearable />
                </div>
                <v-checkbox v-if="!buy_process" v-model="start_process" :label="t('immo.finance.close.start_process')" hide-details color="primary" />
                <v-alert v-else type="info" variant="tonal" density="compact">
                    {{ t('immo.finance.close.process_running') }}
                    <router-link :to="{ name: 'immo-process', params: { id: String(buy_process.process_id) } }">{{ buy_process.name }}</router-link>
                </v-alert>
                <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
                <div class="u4-row u4-row--end">
                    <v-btn class="u4-labelled" color="primary" variant="flat" prepend-icon="mdi-home-import-outline" :disabled="!prospect.owner_id || !store.can('acquisition.close')" :loading="busy" @click="confirm_open = true">{{ t('immo.finance.close.convert_btn') }}</v-btn>
                </div>
            </section-card>

            <section-card :title="t('immo.finance.close.reject')" icon="mdi-close-circle-outline">
                <p class="u4-muted u4-small">{{ t('immo.finance.close.reject_text') }}</p>
                <div class="u4-fields">
                    <v-select v-model="reject.reason" :items="reasons" :label="t('immo.finance.close.reason')" />
                    <v-text-field v-model="reject.text" :label="t('immo.finance.close.reason_text')" />
                    <v-text-field v-model="reject.reconsider_on" type="date" :label="t('immo.finance.close.reconsider')" />
                </div>
                <div class="u4-row u4-row--end"><v-btn variant="tonal" :disabled="!reject.reason" @click="do_reject">{{ t('immo.finance.close.reject_btn') }}</v-btn></div>
            </section-card>
        </template>

        <!-- Nach der Überführung -->
        <template v-else>
            <v-alert type="success" variant="tonal" density="compact">
                {{ t('immo.finance.close.done') }}
                <router-link v-if="acq?.objects?.length" :to="building_route">{{ t('immo.finance.close.open_building') }}</router-link>
            </v-alert>
            <v-progress-linear v-if="loading" indeterminate />

            <section-card :title="t('immo.finance.close.split')" icon="mdi-chart-pie">
                <p class="u4-small u4-muted">{{ t('immo.finance.close.split_text') }}</p>
                <div v-if="acq" class="u4-grid">
                    <finance-kpi :label="t('immo.finance.close.price_land')" :value="formatMoney(acq.acquisition?.price_land)" />
                    <finance-kpi :label="t('immo.finance.close.price_building')" :value="formatMoney(acq.acquisition?.price_building)" />
                    <finance-kpi :label="t('immo.finance.close.costs_total')" :value="formatMoney(acq.basis?.costs_total)" :hint="t('immo.finance.close.costs_hint')" />
                    <finance-kpi :label="t('immo.finance.close.building_basis')" :value="formatMoney(acq.basis?.split?.building)" :hint="t('immo.finance.close.basis_hint')" />
                </div>
                <v-alert v-for="w in acq?.basis?.warnings || []" :key="w.code" type="warning" variant="tonal" density="compact">{{ w.text }}</v-alert>
                <div class="u4-fields">
                    <v-select v-model="split.method" :items="split_methods" :label="t('immo.finance.close.split_method')" />
                    <v-text-field v-if="split.method === 'sachwert_ratio'" v-model="split.land_share_pct" type="number" min="0" max="100" :label="t('immo.finance.close.land_share')" suffix="%" />
                    <template v-if="split.method === 'bmf_tool'">
                        <v-text-field v-model="split.land_value_per_m2" type="number" min="0" :label="t('immo.finance.close.land_per_m2')" suffix="€/m²" />
                        <v-text-field v-model="split.area_m2" type="number" min="0" :label="t('immo.finance.close.plot_area')" suffix="m²" />
                        <v-text-field v-model="split.building_value" type="number" min="0" :label="t('immo.finance.close.building_value')" suffix="€" />
                    </template>
                    <template v-if="['contract_stated', 'appraisal', 'manual'].includes(split.method)">
                        <v-text-field v-model="split.land_value" type="number" min="0" :label="t('immo.finance.close.price_land')" suffix="€" />
                        <v-text-field v-model="split.building_value" type="number" min="0" :label="t('immo.finance.close.price_building')" suffix="€" />
                    </template>
                </div>
                <div v-if="suggestion" class="u4-note">
                    {{ t('immo.finance.close.suggestion', { land: formatMoney(suggestion.price_land), building: formatMoney(suggestion.price_building), pct: formatPercent(suggestion.building_share_pct) }) }}
                    <span v-for="w in suggestion.warnings || []" :key="w.code" class="u4-small"> {{ w.text }}</span>
                </div>
                <v-alert v-if="split_error" type="error" variant="tonal" density="compact">{{ store.errorText(split_error) }}</v-alert>
                <div class="u4-row u4-row--end">
                    <v-btn variant="tonal" :disabled="!split_ready" @click="suggest">{{ t('immo.finance.close.suggest') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!suggestion || !store.can('finance.write')" @click="apply_split">{{ t('immo.finance.close.apply') }}</v-btn>
                </div>
                <p class="u4-note u4-note--legal">{{ t('immo.finance.close.split_legal') }}</p>
            </section-card>

            <section-card :title="t('immo.finance.close.closing')" icon="mdi-gavel">
                <div v-if="closing" class="u4-stack">
                    <div class="u4-row">
                        <span><span class="u4-dot" :class="closing.payment_due_allowed ? 'u4-dot--green' : 'u4-dot--red'" />{{ t(closing.payment_due_allowed ? 'immo.finance.close.pay_ok' : 'immo.finance.close.pay_blocked') }}</span>
                        <span><span class="u4-dot" :class="closing.ownership_transfer_allowed ? 'u4-dot--green' : 'u4-dot--red'" />{{ t(closing.ownership_transfer_allowed ? 'immo.finance.close.own_ok' : 'immo.finance.close.own_blocked') }}</span>
                    </div>
                    <p v-if="!(closing.conditions || []).length" class="u4-muted u4-small">{{ t('immo.finance.close.no_conditions') }}</p>
                    <ul v-else class="u4-card-list">
                        <li v-for="c in closing.conditions" :key="c.condition_id" class="u4-row">
                            <span class="u4-grow">{{ c.name }}</span>
                            <v-chip size="small" variant="tonal" :color="c.overdue ? 'error' : undefined">{{ catLabel('condition_statuses_immo', c.status_code) }}</v-chip>
                            <span v-if="c.due_on" class="u4-small u4-muted">{{ formatDate(c.due_on) }}</span>
                        </li>
                    </ul>
                </div>
            </section-card>

            <section-card :title="t('immo.finance.close.takeover')" icon="mdi-account-switch-outline">
                <p class="u4-note u4-note--legal">{{ t('immo.finance.close.takeover_legal') }}</p>
                <div v-if="takeover">
                    <p v-if="!(takeover.takeovers || []).length" class="u4-muted u4-small">{{ t('immo.finance.close.takeover_none') }}</p>
                    <ul v-else class="u4-card-list">
                        <li v-for="x in takeover.takeovers" :key="x.id" class="u4-row">
                            <immo-ref-link v-if="x.contract_id" entity_type="contract" :entity_id="x.contract_id" class="u4-grow" />
                            <span v-else class="u4-grow">{{ t('immo.finance.close.takeover_unit', { n: x.prospect_unit_id }) }}</span>
                            <v-chip size="small" variant="tonal">{{ catLabel('takeover_statuses_immo', x.takeover_status_code) }}</v-chip>
                            <span v-if="x.deposit_expected" class="u4-small">{{ t('immo.finance.close.deposit') }}: {{ formatMoney(x.deposit_expected) }}</span>
                        </li>
                    </ul>
                </div>
                <div class="u4-row u4-row--end">
                    <v-btn class="u4-labelled" variant="tonal" prepend-icon="mdi-format-list-checks" :disabled="!store.can('acquisition.close')" @click="prepare_takeover">{{ t('immo.finance.close.takeover_btn') }}</v-btn>
                    <v-btn class="u4-labelled" variant="text" prepend-icon="mdi-bank-outline" :to="{ name: 'immo-finance', query: { tab: 'loans' } }">{{ t('immo.finance.close.loans_btn') }}</v-btn>
                </div>
            </section-card>
        </template>

        <v-dialog v-model="confirm_open" max-width="520">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.close.confirm_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="confirm_open = false" /></v-card-title>
                <v-card-text>
                    <p>{{ t('immo.finance.close.confirm_text', { title: prospect.title || prospect.street || '' }) }}</p>
                    <p class="u4-note">{{ t('immo.finance.close.confirm_note') }}</p>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="confirm_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" @click="convert">{{ t('immo.finance.close.convert_btn') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import * as toast from '@/core/utils/toasts.js'
import ImmoRefLink from '../immo-ref-link.vue'
import FinanceKpi from './finance-kpi.vue'
import { compact, num, today } from './finance-util.js'
import './finance.css'

const props = defineProps({ prospect: { type: Object, required: true } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()

const deed_date = ref(today())
const transfer_date = ref('')
const building_type_code = ref(props.prospect.building_type_code || null)
const start_process = ref(true)
const buy_process = ref(null)
const busy = ref(false)
const error = ref(null)
const confirm_open = ref(false)
const reject = reactive({ reason: null, text: '', reconsider_on: '' })
const loading = ref(false)
const acq = ref(null)
const closing = ref(null)
const takeover = ref(null)
const suggestion = ref(null)
const split_error = ref(null)
const split = reactive({ method: 'sachwert_ratio', land_share_pct: '', land_value_per_m2: '', area_m2: '', building_value: '', land_value: '' })

const acquisition_id = computed(() => props.prospect.acquisition_id)
const building_types = computed(() => catItems('building_types_immo'))
const reasons = computed(() => catItems('prospect_rejection_reasons_immo'))
const split_methods = computed(() => catItems('acquisition_split_methods_immo'))
// Je Verfahren werden andere Angaben gebraucht; ohne sie bliebe nur eine allgemeine Fehlermeldung
const split_ready = computed(() => {
    const f = k => Number(split[k]) > 0
    if (split.method === 'sachwert_ratio') return f('land_share_pct')
    if (split.method === 'bmf_tool') return f('land_value_per_m2') && f('area_m2') && f('building_value')
    return f('land_value') && f('building_value')
})
const building_route = computed(() => {
    const b = (acq.value?.objects || []).find(o => o.building_id)
    return b ? { name: 'immo-building', params: { id: String(b.building_id) } } : { name: 'immo-objects' }
})

async function load_process() {
    try {
        const res = await store.immoCall('immo_process_list', { entity_type: 'prospect', entity_id: Number(props.prospect.id) })
        buy_process.value = (res.processes || []).find(p => p.template_code === 'buy_property' && !['done', 'cancelled'].includes(p.status_code)) || null
    } catch { buy_process.value = null }
}

async function load_acquisition() {
    if (!acquisition_id.value) return
    loading.value = true
    try {
        const id = acquisition_id.value
        const [a, c] = await store.immoBatch([{ fn: 'getImmoAcquisition', payload: { acquisition_id: id } }, { fn: 'checkImmoAcquisitionClosing', payload: { acquisition_id: id, update_payments: false } }])
        acq.value = a
        closing.value = c
        if (!takeover.value) takeover.value = { takeovers: [] }
    } catch (e) { store.showError(e) } finally { loading.value = false }
}

async function convert() {
    busy.value = true
    error.value = null
    try {
        if (start_process.value && !buy_process.value) {
            try { await store.immoCall('immo_process_start', { template_code: 'buy_property', entity_type: 'prospect', entity_id: Number(props.prospect.id), owner_id: props.prospect.owner_id }) } catch (e) { store.showError(e) }
        }
        await store.immoCall('convertImmoProspect', { prospect_id: Number(props.prospect.id), ...compact({ deed_date: deed_date.value, transfer_date: transfer_date.value, building_type_code: building_type_code.value }) })
        confirm_open.value = false
        toast.success(t('immo.finance.close.converted'))
        emit('changed')
    } catch (e) {
        confirm_open.value = false
        error.value = e
    } finally { busy.value = false }
}

async function do_reject() {
    try {
        await store.immoCall('rejectImmoProspect', { prospect_id: Number(props.prospect.id), reason: reject.reason, ...compact({ text: reject.text, reconsider_on: reject.reconsider_on }) })
        emit('changed')
    } catch (e) { store.showError(e) }
}

function split_payload() {
    return compact({
        acquisition_id: acquisition_id.value, split_method_code: split.method, land_share_pct: num(split.land_share_pct), land_value_per_m2: num(split.land_value_per_m2),
        area_m2: num(split.area_m2), building_value: num(split.building_value), land_value: num(split.land_value),
    })
}
async function suggest() {
    split_error.value = null
    try { suggestion.value = await store.immoCall('suggestImmoPriceSplit', split_payload()) } catch (e) { suggestion.value = null; split_error.value = e }
}
async function apply_split() {
    split_error.value = null
    try {
        await store.immoCall('applyImmoPriceSplit', { ...split_payload(), split_source_code: 'manual' })
        suggestion.value = null
        toast.success(t('immo.finance.close.split_saved'))
        await load_acquisition()
    } catch (e) { split_error.value = e }
}
async function prepare_takeover() {
    try {
        takeover.value = await store.immoCall('prepareImmoTakeover', { acquisition_id: acquisition_id.value })
    } catch (e) { store.showError(e) }
}

watch(acquisition_id, () => load_acquisition())
onMounted(() => { load_process(); load_acquisition() })
</script>

<style scoped>
.u4-close-list { margin: 0 0 var(--oserp-gap); padding-left: var(--oserp-gap-lg); }
</style>
