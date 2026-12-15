<!-- src/features/immo/components/billing/billing-legacy-dialog.vue -->
<!--
    Bereits erstellte Abrechnung nacherfassen (Altbestand): Haus, Zeitraum, je Mieter Kostenanteil, Vorauszahlung und Zustelldatum;
    die Abrechnung wird sofort festgeschrieben übernommen (immoSettlementImportLegacy). Ohne Zustelldatum entsteht ein Klärungspunkt.
    Das PDF der damaligen Abrechnung lässt sich anhängen. Event: imported(settlement_id)
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="860" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.bill.legacy.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="immo-bill-dlg__hint">{{ t('immo.bill.legacy.hint') }}</p>
                <v-progress-linear v-if="loading" indeterminate />
                <v-row density="compact">
                    <v-col cols="12" md="6"><v-select v-model="group_id" :items="groups" item-title="label" item-value="key" :label="t('immo.bill.create.house')" :error-messages="field_errors.billing_group_id" /></v-col>
                    <v-col cols="6" md="3"><v-text-field v-model="from" type="date" :label="t('immo.bill.create.from')" :error-messages="field_errors.period_from" /></v-col>
                    <v-col cols="6" md="3"><v-text-field v-model="to" type="date" :label="t('immo.bill.create.to')" :error-messages="field_errors.period_to" /></v-col>
                    <v-col cols="12" sm="6" md="4"><v-text-field v-model="total_costs" type="number" step="0.01" :label="t('immo.bill.legacy.total_costs')" :hint="t('immo.bill.legacy.total_costs_hint')" persistent-hint :error-messages="field_errors.total_costs" /></v-col>
                    <v-col cols="12" sm="6" md="4"><v-text-field v-model="delivered_on" type="date" :label="t('immo.bill.legacy.delivered_all')" :hint="t('immo.bill.legacy.delivered_all_hint')" persistent-hint :error-messages="field_errors.delivered_on" /></v-col>
                    <v-col cols="12" md="4" class="immo-bill-legacy__pdf">
                        <v-btn variant="tonal" prepend-icon="mdi-paperclip" class="immo-bill-touch" @click="upload_open = true">{{ document_id ? t('immo.bill.legacy.pdf_attached') : t('immo.bill.legacy.pdf_attach') }}</v-btn>
                    </v-col>
                </v-row>

                <h4 class="immo-bill-dlg__h">{{ t('immo.bill.legacy.tenants') }}</h4>
                <div v-for="(r, i) in rows" :key="i" class="immo-bill-legacy__row">
                    <v-select v-model="r.contract_id" :items="contracts" item-title="label" item-value="key" :label="t('immo.bill.legacy.contract')" class="immo-bill-legacy__c" />
                    <v-text-field v-model="r.total_costs" type="number" step="0.01" :label="t('immo.bill.legacy.costs')" />
                    <v-text-field v-model="r.prepay_total" type="number" step="0.01" :label="t('immo.bill.legacy.prepay')" />
                    <v-text-field v-model="r.delivered_on" type="date" :label="t('immo.bill.legacy.delivered')" />
                    <v-btn icon="mdi-delete-outline" variant="text" class="immo-bill-touch" :aria-label="t('immo.delete')" :disabled="rows.length < 2" @click="rows.splice(i, 1)" />
                </div>
                <v-btn variant="text" prepend-icon="mdi-plus" class="immo-bill-touch" @click="addRow">{{ t('immo.bill.legacy.add_tenant') }}</v-btn>

                <v-alert v-if="error_text" type="error" variant="tonal" density="compact" class="mt-3">{{ error_text }}</v-alert>
                <v-alert v-for="(w, i) in warnings" :key="i" type="warning" variant="tonal" density="compact" class="mt-3">{{ w.message }}</v-alert>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" class="immo-bill-touch" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" class="immo-bill-touch" :loading="busy" :disabled="!can_save" data-bill="legacy-save" @click="save">{{ t('immo.bill.legacy.save') }}</v-btn>
            </v-card-actions>
        </v-card>
        <immo-upload-dialog v-model="upload_open" @uploaded="onUploaded" />
    </v-dialog>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import ImmoUploadDialog from '../immo-upload-dialog.vue'

const props = defineProps({ modelValue: Boolean })
const emit = defineEmits(['update:modelValue', 'imported'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const groups = ref([])
const contracts = ref([])
const loading = ref(false)
const group_id = ref(null)
const from = ref('')
const to = ref('')
const total_costs = ref('')
const delivered_on = ref('')
const document_id = ref(null)
const rows = ref([])
const busy = ref(false)
const error_text = ref('')
const field_errors = ref({})
const warnings = ref([])
const upload_open = ref(false)

const emptyRow = () => ({ contract_id: null, total_costs: '', prepay_total: '', delivered_on: '' })
const addRow = () => rows.value.push(emptyRow())
const can_save = computed(() => group_id.value && from.value && to.value && rows.value.length && rows.value.every(r => r.contract_id && r.total_costs !== '' && r.prepay_total !== ''))

async function open() {
    const y = new Date().getFullYear() - 2
    group_id.value = null; from.value = `${y}-01-01`; to.value = `${y}-12-31`; total_costs.value = ''; delivered_on.value = ''; document_id.value = null
    rows.value = [emptyRow()]; error_text.value = ''; field_errors.value = {}; warnings.value = []
    loading.value = true
    try {
        const filter = store.owner_id ? [{ column: 'owner_id', op: 'eq', value: store.owner_id }] : []
        const [g, c] = await store.immoBatch([
            { fn: 'entityList', payload: { entity: 'billing_groups_immo', filter, limit: 200, columns: ['name', 'owner_id'] } },
            { fn: 'entityList', payload: { entity: 'contracts_immo', filter, limit: 500, columns: ['contract_no', 'title'] } },
        ])
        groups.value = g.rows || []
        contracts.value = c.rows || []
        if (groups.value.length === 1) group_id.value = groups.value[0].key
    } catch (e) {
        error_text.value = store.errorText(e)
    } finally {
        loading.value = false
    }
}

function onUploaded(res) { document_id.value = res?.document_id || null }

async function save() {
    busy.value = true; error_text.value = ''; field_errors.value = {}; warnings.value = []
    try {
        const payload = {
            billing_group_id: group_id.value, period_from: from.value, period_to: to.value, source: 'manual_entry',
            ...(total_costs.value !== '' ? { total_costs: total_costs.value } : {}), ...(delivered_on.value ? { delivered_on: delivered_on.value } : {}), ...(document_id.value ? { document_id: document_id.value } : {}),
            tenants: rows.value.map(r => ({ contract_id: r.contract_id, total_costs: r.total_costs, prepay_total: r.prepay_total, ...(r.delivered_on ? { delivered_on: r.delivered_on } : {}) })),
        }
        const res = await store.immoCall('immoSettlementImportLegacy', payload)
        warnings.value = res.warnings || []
        emit('update:modelValue', false)
        emit('imported', res.settlement_id)
    } catch (e) {
        error_text.value = e.isMissing ? t('immo.bill.legacy.missing') : store.errorText(e)
        field_errors.value = store.fieldErrors(e)
    } finally {
        busy.value = false
    }
}

watch(() => props.modelValue, (v) => { if (v) open() })
</script>

<style scoped>
.immo-bill-dlg__hint { margin: 0 0 var(--oserp-gap); color: var(--oserp-text-muted); }
.immo-bill-dlg__h { margin: var(--oserp-gap) 0 var(--oserp-gap-sm); font-size: 1rem; }
.immo-bill-touch { min-height: 44px; }
.immo-bill-legacy__pdf { display: flex; align-items: center; }
.immo-bill-legacy__row { display: grid; grid-template-columns: minmax(180px, 2fr) 1fr 1fr 1fr auto; gap: var(--oserp-gap-sm); align-items: start; }
@media (max-width: 719px) { .immo-bill-legacy__row { grid-template-columns: 1fr 1fr; padding-bottom: var(--oserp-gap); border-bottom: 1px solid var(--oserp-border-soft); } .immo-bill-legacy__c { grid-column: 1 / -1; } }
</style>
