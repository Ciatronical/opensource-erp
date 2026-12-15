<!-- src/features/immo/components/billing/billing-cost-dialog.vue -->
<!--
    Kostenposition anlegen oder ändern (saveCostItem). Neue Positionen gehören zum Abrechnungskreis der Abrechnung, im Leistungszeitraum
    ist der Abrechnungszeitraum vorbelegt. Props: modelValue, cost_item_id (leer = neu), preset { cost_type_code? }. Events: saved, upload
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="640" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ cost_item_id ? t('immo.bill.cost.edit_title') : t('immo.bill.cost.new_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <v-progress-linear v-if="loading" indeterminate />
                <v-row density="compact">
                    <v-col cols="12"><v-autocomplete v-model="f.cost_type_code" :items="type_items" :label="t('immo.bill.cost.type') + ' *'" :error-messages="errors.cost_type_code" /></v-col>
                    <v-col cols="12"><v-text-field v-model="f.amount_gross" type="number" step="0.01" inputmode="decimal" :label="t('immo.bill.cost.amount') + ' *'" suffix="€" class="immo-bill-dlg__amount" :error-messages="errors.amount_gross" data-bill="cost-amount" /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="f.period_from" type="date" :label="t('immo.bill.cost.from') + ' *'" :error-messages="errors.period_from" /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="f.period_to" type="date" :label="t('immo.bill.cost.to') + ' *'" :error-messages="errors.period_to" /></v-col>
                    <v-col cols="12" class="immo-bill-dlg__attach">
                        <v-btn variant="tonal" color="primary" prepend-icon="mdi-paperclip" class="immo-bill-touch" @click="emit('upload')">{{ t('immo.bill.cost.attach') }}</v-btn>
                        <span class="immo-bill-dlg__sub">{{ t('immo.bill.cost.attach_hint') }}</span>
                    </v-col>
                </v-row>
                <immo-more v-model="more_open" :hint="t('immo.bill.cost.more_hint')">
                    <v-row density="compact">
                        <v-col cols="12"><v-text-field v-model="f.title" :label="t('immo.bill.cost.name')" :hint="t('immo.bill.cost.name_hint')" persistent-hint :error-messages="errors.title" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.invoice_no" :label="t('immo.bill.cost.invoice_no')" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.invoice_date" type="date" :label="t('immo.bill.cost.invoice_date')" /></v-col>
                        <v-col cols="12"><v-text-field v-model="f.non_allocable_amount" type="number" step="0.01" inputmode="decimal" :label="t('immo.bill.cost.non_allocable')" :hint="t('immo.bill.cost.non_allocable_hint')" persistent-hint suffix="€" :error-messages="errors.non_allocable_amount" /></v-col>
                        <v-col cols="12"><v-select v-model="f.cost_principle_code" :items="principle_items" :label="t('immo.bill.cost.principle')" :hint="t('immo.bill.cost.principle_hint')" persistent-hint clearable data-bill="cost-principle" /></v-col>
                        <v-col cols="12"><v-switch v-model="f.is_provisional" color="primary" :label="t('immo.bill.cost.provisional')" :hint="t('immo.bill.cost.provisional_hint')" persistent-hint /></v-col>
                    </v-row>
                </immo-more>
                <v-alert v-if="error_text" type="error" variant="tonal" density="compact" class="mt-3">{{ error_text }}</v-alert>
            </v-card-text>
            <v-card-actions class="immo-bill-dlg__actions">
                <v-spacer />
                <v-btn variant="text" size="large" class="immo-bill-touch" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" prepend-icon="mdi-check" class="immo-bill-touch" data-bill="cost-save" :loading="busy" :disabled="!f.cost_type_code || !f.period_from || !f.period_to || f.amount_gross === ''" @click="save">{{ t('immo.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { catItems, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { useSettlementWork } from './useSettlementWork.js'
import ImmoMore from '../immo-more.vue'

const props = defineProps({ modelValue: Boolean, cost_item_id: { type: [Number, String], default: null }, preset: { type: Object, default: () => ({}) } })
const emit = defineEmits(['update:modelValue', 'saved', 'upload'])
const { t } = useI18n()
const display = useDisplay()
const work = useSettlementWork()
const store = work.store

const type_items = computed(() => catItems('cost_types_immo'))
const principle_items = computed(() => catItems('cost_principles_immo'))
const blank = () => ({ cost_type_code: null, cost_principle_code: null, title: '', invoice_no: '', invoice_date: '', period_from: work.head.value?.period_from || '', period_to: work.head.value?.period_to || '', amount_gross: '', non_allocable_amount: '', is_provisional: false })
const f = reactive(blank())
const loading = ref(false)
const busy = ref(false)
const error_text = ref('')
const errors = ref({})
const more_open = ref(false)
const MORE_FIELDS = ['title', 'invoice_no', 'invoice_date', 'non_allocable_amount', 'cost_principle_code', 'is_provisional']

async function open() {
    ensureCatalog('cost_types_immo'); ensureCatalog('cost_principles_immo')
    Object.assign(f, blank(), props.preset || {})
    error_text.value = ''; errors.value = {}
    more_open.value = false
    if (!props.cost_item_id) return
    loading.value = true
    try {
        const r = await store.immoCall('entityGet', { entity: 'cost_items_immo', id: Number(props.cost_item_id) })
        const v = r.values || r.record || r
        Object.assign(f, { cost_type_code: v.cost_type_code, title: v.title || '', invoice_no: v.invoice_no || '', invoice_date: v.invoice_date || '', period_from: v.period_from, period_to: v.period_to,
            amount_gross: v.amount_gross ?? '', non_allocable_amount: v.non_allocable_amount ?? '', is_provisional: !!v.is_provisional, cost_principle_code: v.cost_principle_code || null })
        // schon ausgefüllte seltene Angaben gleich zeigen
        more_open.value = !!(f.title || f.invoice_no || f.invoice_date || f.is_provisional || Number(f.non_allocable_amount))
    } catch (e) {
        error_text.value = store.errorText(e)
    } finally {
        loading.value = false
    }
}

async function save() {
    busy.value = true; error_text.value = ''; errors.value = {}
    const payload = { cost_type_code: f.cost_type_code, title: f.title || null, invoice_no: f.invoice_no || null, invoice_date: f.invoice_date || null, period_from: f.period_from, period_to: f.period_to,
        amount_gross: f.amount_gross, non_allocable_amount: f.non_allocable_amount === '' ? null : f.non_allocable_amount, is_provisional: !!f.is_provisional, cost_principle_code: f.cost_principle_code || null, status_code: 'confirmed' }
    if (props.cost_item_id) payload.id = Number(props.cost_item_id)
    else payload.billing_group_id = work.head.value.billing_group_id
    try {
        const res = await store.immoCall('saveCostItem', payload)
        ;(res.warnings || []).forEach(w => toast.warning(typeof w === 'string' ? w : (w.message || w.text || '')))
        toast.success(t('immo.bill.cost.saved'))
        emit('update:modelValue', false)
        emit('saved', res)
    } catch (e) {
        error_text.value = store.errorText(e)
        errors.value = store.fieldErrors(e)
        if (Object.keys(errors.value).some(k => MORE_FIELDS.includes(k))) more_open.value = true
    } finally {
        busy.value = false
    }
}
watch(() => props.modelValue, (v) => { if (v) open() })
</script>

<style scoped>
.immo-bill-touch { min-height: 44px; }
.immo-bill-dlg__sub { color: var(--oserp-text-muted); }
.immo-bill-dlg__attach { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm) var(--oserp-gap); }
.immo-bill-dlg__amount :deep(input) { font-size: 1.25rem; font-weight: 600; }
.immo-bill-dlg__actions { padding: var(--oserp-gap) var(--oserp-gap-lg) var(--oserp-gap-lg); }
</style>
