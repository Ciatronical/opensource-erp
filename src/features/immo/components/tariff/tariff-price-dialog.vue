<!-- src/features/immo/components/tariff/tariff-price-dialog.vue -->
<!--
    Preisstand eines Liefervertrags erfassen oder ändern (saveSupplyPrice). Ein neuer Stand beendet den früheren derselben Art
    automatisch am Tag davor (das macht die Datenbank). Der Verlauf bleibt erhalten.

    Props: modelValue, contract_id, price (vorhandener Stand mit id; leer = neu), unit_code (Vorschlag aus dem Vertrag)
    Events: update:modelValue, saved
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="560" @update:model-value="emit('update:modelValue', $event)">
        <v-card class="tf">
            <v-card-title class="d-flex align-center">{{ price ? t('immo.tariff.price.title_edit') : t('immo.tariff.price.title_new') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="tf-price__help">{{ t('immo.tariff.price.help') }}</p>
                <v-row density="compact">
                    <v-col cols="12"><v-select v-model="f.price_kind_code" :items="kinds" :label="t('immo.tariff.price.kind')" :error-messages="errors.price_kind_code" data-test="price-kind" /></v-col>
                    <v-col cols="7"><v-text-field v-model="f.amount" inputmode="decimal" :label="t('immo.tariff.price.amount')" :error-messages="errors.amount" data-test="price-amount" /></v-col>
                    <v-col cols="5"><v-select v-model="f.currency" :items="currencies" :label="t('immo.tariff.price.currency')" :error-messages="errors.currency" /></v-col>
                    <v-col v-if="per_period" cols="12"><v-select v-model="f.per_interval_code" :items="intervals" :label="t('immo.tariff.price.interval')" :error-messages="errors.per_interval_code" /></v-col>
                    <v-col v-else cols="12"><v-select v-model="f.unit_code" :items="units" :label="t('immo.tariff.price.unit')" clearable :error-messages="errors.unit_code" /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="f.valid_from" type="date" :label="t('immo.tariff.price.valid_from')" :error-messages="errors.valid_from" data-test="price-from" /></v-col>
                    <v-col cols="12" sm="6"><v-text-field v-model="f.valid_to" type="date" :label="t('immo.tariff.price.valid_to')" clearable :error-messages="errors.valid_to" /></v-col>
                    <v-col cols="12" sm="6"><v-select v-model="f.register_type_code" :items="registers" :label="t('immo.tariff.price.register')" clearable :hint="t('immo.tariff.price.register_hint')" persistent-hint :error-messages="errors.register_type_code" /></v-col>
                    <v-col cols="12" sm="6"><v-switch v-model="f.is_gross" color="primary" :label="t('immo.tariff.price.gross')" hide-details /></v-col>
                    <v-col v-if="!f.is_gross" cols="12" sm="6"><v-text-field v-model="f.tax_rate" inputmode="decimal" suffix="%" :label="t('immo.tariff.price.tax_rate')" :error-messages="errors.tax_rate" /></v-col>
                    <v-col cols="12"><v-text-field v-model="f.note" :label="t('immo.tariff.price.note')" /></v-col>
                </v-row>
                <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-2">{{ store.errorText(error) }}</v-alert>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" :loading="saving" data-test="price-save" @click="save">{{ t('immo.save') }}</v-btn>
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

const props = defineProps({ modelValue: Boolean, contract_id: { type: [Number, String], required: true }, price: { type: Object, default: null }, unit_code: { type: String, default: '' } })
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const kinds = computed(() => catItems('price_kinds_immo'))
const units = computed(() => catItems('measure_units_immo'))
const intervals = computed(() => catItems('billing_intervals_immo'))
const registers = computed(() => catItems('register_types_immo'))
const currencies = computed(() => [{ value: 'ct', title: t('immo.tariff.price.currency_ct') }, { value: 'EUR', title: t('immo.tariff.price.currency_eur') }])
const per_period_kinds = ref(new Set())
const per_period = computed(() => per_period_kinds.value.has(f.price_kind_code))

const f = reactive({})
const errors = ref({})
const error = ref(null)
const saving = ref(false)

const s = (v) => (v === null || v === undefined ? '' : String(v))
async function open() {
    errors.value = {}; error.value = null
    const p = props.price
    Object.assign(f, {
        price_kind_code: p?.price_kind_code || 'work_price', amount: s(p?.amount), currency: p?.currency || 'ct', per_interval_code: p?.per_interval_code || null, unit_code: p?.unit_code || props.unit_code || null,
        valid_from: p?.valid_from || new Date().toISOString().slice(0, 10), valid_to: p?.valid_to || '', register_type_code: p?.register_type_code || null, is_gross: p ? p.is_gross !== false : true,
        tax_rate: s(p?.tax_rate), note: s(p?.note),
    })
    try {
        const res = await store.immoCall('entityList', { entity: 'price_kinds_immo', limit: 100, include_inactive: true })
        per_period_kinds.value = new Set((res.rows || []).filter(r => r.values?.is_per_period).map(r => r.key))
    } catch { /* ohne Angabe bleibt das Intervall verborgen; die Datenbank meldet es dann am Feld */ }
}
watch(() => props.modelValue, o => { if (o) open() })
watch(() => f.price_kind_code, k => { if (per_period_kinds.value.has(k) && !f.per_interval_code) f.per_interval_code = 'monthly' })

async function save() {
    errors.value = {}; error.value = null
    const amount = parseNumber(f.amount)
    if (amount === null) { errors.value = { amount: t(f.amount === '' ? 'immo.error.IMMO_REQUIRED' : 'immo.tariff.form.number_invalid') }; return }
    if (!f.valid_from) { errors.value = { valid_from: t('immo.error.IMMO_REQUIRED') }; return }
    saving.value = true
    try {
        await store.immoCall('saveSupplyPrice', {
            contract_id: Number(props.contract_id), ...(props.price?.id ? { id: props.price.id } : {}),
            price_kind_code: f.price_kind_code, amount, currency: f.currency, valid_from: f.valid_from, valid_to: f.valid_to || null, register_type_code: f.register_type_code || null,
            unit_code: per_period.value ? null : (f.unit_code || null), per_interval_code: per_period.value ? f.per_interval_code : null, is_gross: !!f.is_gross,
            tax_rate: f.is_gross ? null : parseNumber(f.tax_rate), note: f.note || null,
        })
        emit('saved')
        emit('update:modelValue', false)
    } catch (e) {
        errors.value = store.fieldErrors(e)
        if (!Object.keys(errors.value).length) error.value = e
    } finally {
        saving.value = false
    }
}
</script>

<style scoped>
.tf-price__help { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
</style>
