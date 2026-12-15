<!-- src/features/immo/components/finance/loan-create-dialog.vue -->
<!-- Darlehen anlegen: Vertrag, Gläubiger, Darlehenssumme, Konditionen der ersten Phase und erste Auszahlung in einem Zug -->
<template>
    <v-dialog :model-value="modelValue" max-width="680" :fullscreen="display.xs.value" @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.finance.loan.create') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text class="u4-stack">
                <p class="loan-new__lead">{{ t('immo.finance.loan.create_hint') }}</p>
                <v-text-field v-model="form.title" :label="t('immo.finance.loan.name') + ' *'" :hint="t('immo.finance.loan.name_hint')" persistent-hint autofocus :error-messages="errors.title" data-immo-loan="title" />
                <div class="u4-fields u4-fields--2">
                    <immo-field v-if="!store.owner_id" v-model="form.owner_id" :column="owner_column" entity="contracts_immo" :label_text="t('immo.finance.tax.owner')" :error="errors.owner_id" />
                    <contracts-lookup v-model="form.lender_party_id" entity="parties_immo" :label="t('immo.finance.fin.lender')" clearable />
                    <v-text-field v-model="form.nominal_amount" type="number" min="0" step="1000" :label="t('immo.finance.loan.nominal') + ' *'" suffix="€" :error-messages="errors.nominal_amount" data-immo-loan="nominal" />
                    <v-text-field v-model="form.rate_nominal" type="number" min="0" step="0.01" :label="t('immo.finance.loan.rate_year')" suffix="%" />
                    <v-text-field v-model="form.initial_repayment_pct" type="number" min="0" step="0.1" :label="t('immo.finance.loan.repayment_year')" suffix="%" />
                    <v-text-field v-model="form.valid_from" type="date" :label="t('immo.finance.loan.start')" />
                    <v-text-field v-model="form.fixed_rate_until" type="date" :label="t('immo.finance.loan.fixed_until')" />
                </div>
                <immo-more v-model="more_open" :hint="t('immo.finance.loan.more_hint')">
                    <div class="u4-fields u4-fields--2">
                        <v-select v-model="form.loan_type_code" :items="loan_types" :label="t('immo.finance.loan.type')" />
                        <v-select v-model="form.repayment_type_code" :items="repayment_types" :label="t('immo.finance.loan.repayment_type')" />
                        <v-select v-model="form.interest_method_code" :items="interest_methods" :label="t('immo.finance.loan.interest_method')" :hint="t('immo.finance.loan.interest_method_hint')" persistent-hint />
                        <v-text-field v-model="form.disbursed_on" type="date" :label="t('immo.finance.loan.disbursed_on')" :hint="t('immo.finance.loan.disbursed_hint')" persistent-hint />
                        <v-text-field v-model="form.first_instalment_on" type="date" :label="t('immo.finance.loan.first_instalment')" />
                    </div>
                </immo-more>
                <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
            </v-card-text>
            <v-card-actions class="loan-new__actions">
                <v-spacer />
                <v-btn variant="text" size="large" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" prepend-icon="mdi-check" data-immo-loan="save" :loading="saving" :disabled="!form.title || !form.owner_id || !form.nominal_amount" @click="save">{{ t('immo.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { catItems } from '../../composables/useImmoCatalog.js'
import ImmoField from '../immo-field.vue'
import ImmoMore from '../immo-more.vue'
import ContractsLookup from '../contracts/contracts-lookup.vue'
import { compact, num, today } from './finance-util.js'
import './finance.css'

const props = defineProps({ modelValue: Boolean })
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const owner_column = computed(() => ({ name: 'owner_id', kind: 'reference', required: true, ref: { type: 'table', entity: 'owners_immo' }, label: t('immo.finance.tax.owner') }))
const blank = () => ({
    title: '', owner_id: store.owner_id || null, lender_party_id: null, loan_type_code: 'annuity_loan', nominal_amount: '', rate_nominal: '', initial_repayment_pct: 2,
    repayment_type_code: 'annuity', interest_method_code: 'thirty_360', valid_from: today(), fixed_rate_until: '', disbursed_on: today(), first_instalment_on: '',
})
const form = reactive(blank())
const errors = reactive({})
const error = ref(null)
const saving = ref(false)
const more_open = ref(false)
const loan_types = computed(() => catItems('loan_types_immo'))
const repayment_types = computed(() => catItems('repayment_types_immo'))
const interest_methods = computed(() => catItems('interest_methods_immo'))

watch(() => props.modelValue, open => { if (open) { Object.assign(form, blank()); more_open.value = false; error.value = null; Object.keys(errors).forEach(k => delete errors[k]) } })

async function save() {
    saving.value = true
    error.value = null
    Object.keys(errors).forEach(k => delete errors[k])
    try {
        const contract = await store.immoCall('entitySave', { entity: 'contracts_immo', values: { contract_type_code: 'loan_in', title: form.title, owner_id: form.owner_id, valid_from: form.valid_from || today() } })
        const contract_id = Number(contract.key)
        if (form.lender_party_id) {
            await store.immoCall('entitySave', { entity: 'contract_parties_immo', values: { contract_id, party_id: form.lender_party_id, role_type_code: 'lender', is_primary: true, valid_from: form.valid_from || today() } })
        }
        await store.immoCall('saveImmoLoan', {
            contract_id,
            loan: compact({ loan_type_code: form.loan_type_code, nominal_amount: num(form.nominal_amount), first_instalment_on: form.first_instalment_on }),
            terms: [compact({
                phase_no: 1, valid_from: form.valid_from, rate_nominal: num(form.rate_nominal) ?? 0, interest_method_code: form.interest_method_code, repayment_type_code: form.repayment_type_code,
                initial_repayment_pct: num(form.initial_repayment_pct), is_variable_rate: false, fixed_rate_until: form.fixed_rate_until,
            })],
            disbursements: form.disbursed_on ? [{ disbursed_on: form.disbursed_on, amount: num(form.nominal_amount) }] : [],
        })
        emit('saved', contract_id)
        emit('update:modelValue', false)
    } catch (e) {
        error.value = e
        Object.assign(errors, store.fieldErrors(e))
    } finally { saving.value = false }
}
</script>

<style scoped>
.loan-new__lead { margin: 0; font-size: 1.05rem; }
.loan-new__actions { padding: var(--oserp-gap) var(--oserp-gap-lg) var(--oserp-gap-lg); }
</style>
