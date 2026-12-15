<!-- src/features/immo/components/billing/billing-cost-take-dialog.vue -->
<!--
    Kostenposition übernehmen: mode "ap" = aus einer ERP-Eingangsrechnung (costItemFromAp), mode "proposal" = aus einem Beleg-Vorschlag der
    KI (costItemFromProposal). Die Position gehört zum Abrechnungskreis der Abrechnung; Kostenart und Zeitraum bestimmt der Benutzer.
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="600" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ mode === 'ap' ? t('immo.bill.take.ap_title') : t('immo.bill.take.proposal_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="immo-bill-dlg__sub">{{ mode === 'ap' ? t('immo.bill.take.ap_hint') : t('immo.bill.take.proposal_hint') }}</p>
                <template v-if="mode === 'ap'">
                    <v-autocomplete v-model="ap_id" :items="invoices" item-title="title" item-value="ap_id" :label="t('immo.bill.take.ap_search')" :loading="inv_loading" no-filter clearable data-bill="take-ap" :no-data-text="t('immo.bill.take.ap_none')" :error-messages="errors.ap_id" @update:search="onSearch" />
                    <v-checkbox v-model="only_free" density="compact" hide-details :label="t('immo.bill.take.only_free')" @update:model-value="loadInvoices" />
                    <v-alert v-if="chosen?.already_assigned" type="warning" variant="tonal" density="compact" class="mt-2">{{ t('immo.bill.take.already') }}</v-alert>
                </template>
                <template v-else>
                    <v-progress-linear v-if="loading" indeterminate />
                    <v-alert v-else-if="!proposals.length" type="info" variant="tonal" density="compact">{{ t('immo.bill.take.no_proposals') }}</v-alert>
                    <v-select v-else v-model="extraction_id" :items="proposals" item-title="label" item-value="key" :label="t('immo.bill.take.proposal')" :error-messages="errors.extraction_id" />
                </template>
                <v-autocomplete v-model="cost_type_code" :items="type_items" :label="t('immo.bill.cost.type')" :error-messages="errors.cost_type_code" />
                <v-row v-if="mode === 'ap'" density="compact">
                    <v-col cols="12" sm="6"><v-text-field v-model="period_from" type="date" :label="t('immo.bill.cost.from')" :error-messages="errors.period_from" /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="period_to" type="date" :label="t('immo.bill.cost.to')" :error-messages="errors.period_to" /></v-col>
                </v-row>
                <v-alert v-if="error_text" type="error" variant="tonal" density="compact">{{ error_text }}</v-alert>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" class="immo-bill-touch" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" class="immo-bill-touch" :loading="busy" :disabled="mode === 'ap' ? (!ap_id || !cost_type_code || !period_from || !period_to) : !extraction_id" @click="save">{{ t('immo.bill.take.go') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { catItems, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { useSettlementWork } from './useSettlementWork.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'

const props = defineProps({ modelValue: Boolean, mode: { type: String, default: 'ap' } })
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const work = useSettlementWork()
const store = work.store

const type_items = computed(() => catItems('cost_types_immo'))
const ap_id = ref(null)
const invoices = ref([])
const inv_loading = ref(false)
const only_free = ref(true)
const chosen = computed(() => invoices.value.find(i => i.ap_id === ap_id.value) || null)
let inv_timer = null
/** Eingangsrechnungen des ERP durchsuchen (listIncomingInvoices) */
async function loadInvoices(search = '') {
    inv_loading.value = true
    try {
        const r = await store.immoCall('listIncomingInvoices', { search: typeof search === 'string' ? search : '', limit: 30, only_unassigned: only_free.value })
        invoices.value = (r.rows || []).map(x => ({ ...x, title: `${x.invnumber} · ${x.vendor_name || ''} · ${formatDate(x.transdate)} · ${formatMoney(x.amount)}` }))
    } catch (e) { error_text.value = store.errorText(e) } finally { inv_loading.value = false }
}
function onSearch(v) { clearTimeout(inv_timer); inv_timer = setTimeout(() => { if (!chosen.value || v !== chosen.value.title) loadInvoices(v || '') }, 300) }
const extraction_id = ref(null)
const cost_type_code = ref(null)
const period_from = ref('')
const period_to = ref('')
const proposals = ref([])
const loading = ref(false)
const busy = ref(false)
const error_text = ref('')
const errors = ref({})

async function open() {
    ensureCatalog('cost_types_immo')
    ap_id.value = null; extraction_id.value = null; cost_type_code.value = null; error_text.value = ''; errors.value = {}
    period_from.value = work.head.value?.period_from || ''; period_to.value = work.head.value?.period_to || ''
    if (props.mode !== 'proposal') { loadInvoices(''); return }
    loading.value = true
    try {
        const r = await store.immoCall('entityList', { entity: 'ai_extractions_immo', filter: [{ column: 'status_code', op: 'in', value: ['proposed', 'in_review', 'partially_applied'] }], sort: [{ column: 'id', dir: 'desc' }], limit: 50, columns: ['document_id', 'kind_code', 'status_code'] })
        proposals.value = (r.rows || []).map(x => ({ key: x.key, label: `${x.labels?.document_id || '#' + x.values?.document_id} · ${x.labels?.kind_code || ''}` }))
    } catch (e) {
        error_text.value = store.errorText(e)
    } finally {
        loading.value = false
    }
}

async function save() {
    busy.value = true; error_text.value = ''; errors.value = {}
    try {
        const g = work.head.value.billing_group_id
        const res = props.mode === 'ap'
            ? await store.immoCall('costItemFromAp', { ap_id: Number(ap_id.value), cost_type_code: cost_type_code.value, period_from: period_from.value, period_to: period_to.value, billing_group_id: g })
            : await store.immoCall('costItemFromProposal', { extraction_id: Number(extraction_id.value), billing_group_id: g, ...(cost_type_code.value ? { cost_type_code: cost_type_code.value } : {}) })
        toast.success(t('immo.bill.take.done'))
        emit('update:modelValue', false)
        emit('saved', res)
    } catch (e) {
        error_text.value = store.errorText(e)
        errors.value = store.fieldErrors(e)
    } finally {
        busy.value = false
    }
}
watch(() => props.modelValue, (v) => { if (v) open() })
</script>

<style scoped>
.immo-bill-touch { min-height: 44px; }
.immo-bill-dlg__sub { margin: 0 0 var(--oserp-gap); font-size: 0.875rem; color: var(--oserp-text-muted); }
</style>
