<!-- src/features/immo/components/tariff/tariff-contract-dialog.vue -->
<!--
    Liefervertrag anlegen oder ändern (saveSupplyContract). Neu: Eigentümer, Art (Strom, Gas, Wasser …), Beginn, Lieferant, Zähler
    und die beiden wichtigsten Preise. Ändern: Stammdaten ohne Preise (Preisstände pflegt der Reiter „Preise“).
    Die Datenbank prüft alles (Postleitzahl, Zähler-Art, Fristen); Fehler stehen am Feld.

    Props: modelValue, contract (Antwort von getSupplyContract.contract; leer = neu), defaults { owner_id }
    Events: update:modelValue, saved(contract_id)
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="720" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card class="tf">
            <v-card-title class="d-flex align-center">{{ is_new ? t('immo.tariff.form.title_new') : t('immo.tariff.form.title_edit') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p v-if="is_new" class="tf-form__lead">{{ t('immo.tariff.form.lead') }}</p>
                <v-row density="compact">
                    <template v-if="is_new">
                        <v-col v-if="!store.owner_id" cols="12" sm="6">
                            <contracts-lookup v-model="f.owner_id" entity="owners_immo" :label="t('immo.tariff.form.owner')" :error="errors.owner_id" />
                        </v-col>
                        <v-col cols="12" sm="6">
                            <v-select v-model="f.medium_code" :items="media" :label="t('immo.tariff.form.medium') + ' *'" :error-messages="errors.medium_code" data-test="form-medium" />
                        </v-col>
                    </template>
                    <v-col cols="12" sm="6">
                        <contracts-lookup v-model="f.supplier_party_id" entity="parties_immo" :label="t('immo.tariff.form.supplier')" :error="errors.supplier_party_id" clearable />
                    </v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="f.valid_from" type="date" :label="t('immo.tariff.form.valid_from') + ' *'" :error-messages="errors.valid_from" data-test="form-valid-from" /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="f.supply_zipcode" inputmode="numeric" maxlength="5" :label="t('immo.tariff.form.zipcode')" :hint="t('immo.tariff.form.zipcode_hint')" persistent-hint :error-messages="errors.supply_zipcode" /></v-col>
                    <v-col v-if="is_new" cols="12">
                        <v-select v-model="f.point_ids" :items="point_items" :label="t('immo.tariff.form.points')" multiple chips closable-chips :no-data-text="t('immo.tariff.form.points_empty')" :hint="t('immo.tariff.form.points_hint')" persistent-hint :loading="points_loading" :error-messages="errors.points" />
                    </v-col>
                </v-row>

                <section v-if="is_new" class="tf-form__block">
                    <h3 class="tf-form__h">{{ t('immo.tariff.form.prices') }}</h3>
                    <p class="tf-form__help">{{ t('immo.tariff.form.prices_help') }}</p>
                    <v-row density="compact">
                        <v-col cols="12" sm="4"><v-text-field v-model="f.work_price" inputmode="decimal" :label="t('immo.tariff.form.work_price')" suffix="ct" :error-messages="errors.work_price" data-test="form-work-price" /></v-col>
                        <v-col cols="12" sm="4"><v-select v-model="f.unit_code" :items="units" :label="t('immo.tariff.form.work_unit')" :error-messages="errors.unit_code" /></v-col>
                        <v-col cols="12" sm="4"><v-text-field v-model="f.base_price" inputmode="decimal" :label="t('immo.tariff.form.base_price')" suffix="€" :hint="t('immo.tariff.form.base_price_hint')" persistent-hint :error-messages="errors.base_price" data-test="form-base-price" /></v-col>
                    </v-row>
                </section>

                <immo-more v-model="more_open" :hint="t('immo.tariff.form.more_hint')">
                    <v-row density="compact">
                        <v-col cols="12" sm="6"><v-text-field v-model="f.tariff_name" :label="t('immo.tariff.form.tariff_name')" :error-messages="errors.tariff_name" /></v-col>
                        <v-col cols="12" sm="6"><v-select v-model="f.tariff_type_code" :items="tariff_types" :label="t('immo.tariff.form.tariff_type')" clearable :hint="t('immo.tariff.form.tariff_type_hint')" persistent-hint :error-messages="errors.tariff_type_code" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.customer_no" :label="t('immo.tariff.form.customer_no')" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.contract_no" :label="t('immo.tariff.form.contract_no')" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.prepayment_amount" inputmode="decimal" :label="t('immo.tariff.form.prepayment_amount')" suffix="€" :error-messages="errors.prepayment_amount" /></v-col>
                        <v-col cols="12" sm="6"><v-select v-model="f.prepayment_interval_code" :items="intervals" :label="t('immo.tariff.form.prepayment_interval')" clearable :error-messages="errors.prepayment_interval_code" /></v-col>
                    </v-row>
                    <h3 class="tf-form__h tf-form__h--sub">{{ t('immo.tariff.form.sec_term') }}</h3>
                    <v-row density="compact">
                        <v-col cols="12" sm="6"><v-text-field v-model="f.valid_to" type="date" :label="t('immo.tariff.form.valid_to')" clearable :error-messages="errors.valid_to" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.signed_on" type="date" :label="t('immo.tariff.form.signed_on')" /></v-col>
                        <v-col cols="12" sm="6"><v-select v-model="f.term_type_code" :items="term_types" :label="t('immo.tariff.form.term_type')" clearable :error-messages="errors.term_type_code" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.min_term_until" type="date" :label="t('immo.tariff.form.min_term_until')" clearable /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.notice_months" inputmode="numeric" :label="t('immo.tariff.form.notice_months')" :error-messages="errors.notice_months" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.notice_days" inputmode="numeric" :label="t('immo.tariff.form.notice_days')" :error-messages="errors.notice_days" /></v-col>
                        <v-col cols="12" sm="6"><v-select v-model="f.notice_term_code" :items="notice_terms" :label="t('immo.tariff.form.notice_term')" clearable :error-messages="errors.notice_term_code" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.renewal_months" inputmode="numeric" :label="t('immo.tariff.form.renewal_months')" :error-messages="errors.renewal_months" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="f.price_guarantee_until" type="date" :label="t('immo.tariff.form.price_guarantee_until')" clearable /></v-col>
                    </v-row>
                    <h3 class="tf-form__h tf-form__h--sub">{{ t('immo.tariff.form.sec_other') }}</h3>
                    <v-row density="compact">
                        <v-col cols="12" sm="6"><v-text-field v-model="f.expected_quantity" inputmode="decimal" :label="t('immo.tariff.form.expected_quantity')" :hint="t('immo.tariff.form.expected_hint')" persistent-hint :error-messages="errors.expected_quantity" /></v-col>
                        <v-col cols="12" sm="6"><v-select v-model="f.expected_unit_code" :items="units" :label="t('immo.tariff.form.expected_unit')" clearable :error-messages="errors.expected_unit_code" /></v-col>
                        <v-col cols="12"><v-text-field v-model="f.title" :label="t('immo.tariff.form.name')" :error-messages="errors.title" /></v-col>
                        <v-col cols="12"><v-textarea v-model="f.note" rows="2" auto-grow :label="t('immo.tariff.form.note')" /></v-col>
                    </v-row>
                </immo-more>

                <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(error) }}</v-alert>
            </v-card-text>
            <v-card-actions class="tf-form__actions">
                <v-spacer />
                <v-btn variant="text" size="large" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" prepend-icon="mdi-check" :loading="saving" data-test="form-save" @click="save">{{ t('immo.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import './tariff.css'
import { computed, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { catItems } from '../../composables/useImmoCatalog.js'
import { parseNumber } from '../meters/useMeters.js'
import ContractsLookup from '../contracts/contracts-lookup.vue'
import ImmoMore from '../immo-more.vue'

const props = defineProps({ modelValue: Boolean, contract: { type: Object, default: null }, defaults: { type: Object, default: () => ({}) } })
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const is_new = computed(() => !props.contract)
const media = computed(() => catItems('media_immo'))
const tariff_types = computed(() => catItems('tariff_types_immo'))
const term_types = computed(() => catItems('term_types_immo'))
const notice_terms = computed(() => catItems('notice_terms_immo'))
const units = computed(() => catItems('measure_units_immo'))
const intervals = computed(() => catItems('billing_intervals_immo'))

const EMPTY = () => ({
    owner_id: null, medium_code: null, supplier_party_id: null, tariff_name: '', tariff_type_code: null, supply_zipcode: '', valid_from: '', valid_to: '', point_ids: [],
    work_price: '', unit_code: null, base_price: '', title: '', customer_no: '', contract_no: '', signed_on: '', term_type_code: null, min_term_until: '', notice_months: '', notice_days: '',
    notice_term_code: null, renewal_months: '', price_guarantee_until: '', expected_quantity: '', expected_unit_code: null, prepayment_amount: '', prepayment_interval_code: null, note: '',
})
const f = reactive(EMPTY())
const errors = ref({})
const error = ref(null)
const saving = ref(false)
const more_open = ref(false)
const MAIN_FIELDS = ['owner_id', 'medium_code', 'supplier_party_id', 'valid_from', 'supply_zipcode', 'points', 'work_price', 'unit_code', 'base_price']
const points = ref([])
const points_loading = ref(false)
const point_items = computed(() => points.value.map(p => ({ value: p.key, title: p.label })))

const s = (v) => (v === null || v === undefined ? '' : String(v))
function fill() {
    Object.assign(f, EMPTY())
    errors.value = {}; error.value = null
    more_open.value = false
    const c = props.contract
    if (!c) {
        f.owner_id = props.defaults?.owner_id || store.owner_id || null
        f.valid_from = new Date().toISOString().slice(0, 10)
        return
    }
    for (const k of ['supplier_party_id', 'tariff_type_code', 'term_type_code', 'notice_term_code', 'expected_unit_code', 'prepayment_interval_code']) f[k] = c[k] ?? null
    for (const k of ['tariff_name', 'supply_zipcode', 'valid_from', 'valid_to', 'title', 'customer_no', 'contract_no', 'signed_on', 'min_term_until', 'notice_months', 'notice_days', 'renewal_months',
        'price_guarantee_until', 'expected_quantity', 'prepayment_amount', 'note']) f[k] = s(c[k])
    f.medium_code = c.medium_code
}
watch(() => props.modelValue, open => { if (open) fill() })

// Zähler der gewählten Art zur Auswahl (neuer Vertrag); die Einheit des ersten Zählers wird für den Arbeitspreis vorgeschlagen
watch(() => [props.modelValue, f.medium_code], async ([open, medium]) => {
    if (!open || !is_new.value || !medium) { points.value = []; return }
    points_loading.value = true
    try {
        const res = await store.immoCall('entityList', { entity: 'meter_points_immo', limit: 200, filter: [{ column: 'medium_code', op: 'eq', value: medium }] })
        points.value = (res.rows || []).filter(r => !r.values?.valid_to)
    } catch { points.value = [] } finally { points_loading.value = false }
})
watch(() => f.point_ids.slice(), ids => {
    if (!ids.length || f.unit_code) return
    const p = points.value.find(x => x.key === ids[0])
    if (p?.values?.unit_code) f.unit_code = p.values.unit_code
})

const num = (v) => parseNumber(v)
async function save() {
    errors.value = {}; error.value = null
    const req = t('immo.error.IMMO_REQUIRED')
    if (is_new.value) {
        if (!f.owner_id) errors.value.owner_id = req
        if (!f.medium_code) errors.value.medium_code = req
    }
    if (!f.valid_from) errors.value.valid_from = req
    const wp = num(f.work_price), bp = num(f.base_price)
    if (is_new.value && f.work_price !== '' && wp === null) errors.value.work_price = t('immo.tariff.form.number_invalid')
    if (is_new.value && f.base_price !== '' && bp === null) errors.value.base_price = t('immo.tariff.form.number_invalid')
    if (is_new.value && wp !== null && !f.unit_code) errors.value.unit_code = req
    if (Object.keys(errors.value).length) return
    const body = {
        supplier_party_id: f.supplier_party_id || null, tariff_name: f.tariff_name || null, tariff_type_code: f.tariff_type_code || null, supply_zipcode: f.supply_zipcode || null,
        valid_from: f.valid_from, valid_to: f.valid_to || null, title: f.title || null, customer_no: f.customer_no || null, contract_no: f.contract_no || null, signed_on: f.signed_on || null,
        term_type_code: f.term_type_code || null, min_term_until: f.min_term_until || null, notice_months: f.notice_months === '' ? null : num(f.notice_months),
        notice_days: f.notice_days === '' ? null : num(f.notice_days), notice_term_code: f.notice_term_code || null, renewal_months: f.renewal_months === '' ? null : num(f.renewal_months),
        price_guarantee_until: f.price_guarantee_until || null, expected_quantity: f.expected_quantity === '' ? null : num(f.expected_quantity), expected_unit_code: f.expected_unit_code || null,
        prepayment_amount: f.prepayment_amount === '' ? null : num(f.prepayment_amount), prepayment_interval_code: f.prepayment_interval_code || null, note: f.note || null,
    }
    if (is_new.value) {
        body.owner_id = f.owner_id; body.medium_code = f.medium_code
        if (f.point_ids.length) body.points = f.point_ids.map((id, i) => ({ meter_point_id: id, valid_from: f.valid_from, is_primary: i === 0 }))
        const prices = []
        if (wp !== null) prices.push({ price_kind_code: 'work_price', amount: wp, currency: 'ct', unit_code: f.unit_code, is_gross: true, valid_from: f.valid_from })
        if (bp !== null) prices.push({ price_kind_code: 'base_price', amount: bp, currency: 'EUR', per_interval_code: 'monthly', is_gross: true, valid_from: f.valid_from })
        if (prices.length) body.prices = prices
    } else {
        body.contract_id = props.contract.contract_id
        if (!body.title) delete body.title
    }
    saving.value = true
    try {
        const res = await store.immoCall('saveSupplyContract', body)
        emit('saved', res.contract_id ?? props.contract?.contract_id)
        emit('update:modelValue', false)
    } catch (e) {
        const fe = store.fieldErrors(e)
        errors.value = fe
        if (Object.keys(fe).some(k => !MAIN_FIELDS.includes(k))) more_open.value = true
        if (!Object.keys(fe).length) error.value = e
    } finally {
        saving.value = false
    }
}
</script>

<style scoped>
.tf-form__block { margin-top: var(--oserp-gap-lg); }
.tf-form__h { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); margin: 0 0 var(--oserp-gap-xs); }
.tf-form__help { color: var(--oserp-text-muted); margin: 0 0 var(--oserp-gap-sm); }
.tf-form__h--sub { margin-top: var(--oserp-gap); }
.tf-form__lead { margin: 0 0 var(--oserp-gap); font-size: 1.05rem; }
.tf-form__actions { padding: var(--oserp-gap) var(--oserp-gap-lg) var(--oserp-gap-lg); }
</style>
