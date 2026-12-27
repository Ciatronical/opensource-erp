<!-- src/features/immo/components/finance/prospect-financing.vue -->
<!-- Finanzierungsangebote zu einem Kandidaten erfassen und nach Gesamtkosten in der Zinsbindung vergleichen -->
<template>
    <div class="u4-stack">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <section-card :title="t('immo.finance.fin.compare')" icon="mdi-bank-transfer">
            <template #actions>
                <v-btn class="u4-labelled" v-if="store.can('prospect.write')" size="small" variant="tonal" prepend-icon="mdi-plus" @click="open_form">{{ t('immo.finance.fin.add') }}</v-btn>
            </template>
            <div v-if="!offers.length && !loading" class="u4-empty">
                <v-icon size="x-large">mdi-bank-outline</v-icon>
                <p>{{ t('immo.finance.fin.empty') }}</p>
                <p class="u4-small">{{ t('immo.finance.fin.empty_hint') }}</p>
            </div>
            <div v-else class="u4-table-wrap">
                <table class="u4-table">
                    <thead>
                        <tr>
                            <th>{{ t('immo.finance.acq.rank') }}</th><th>{{ t('immo.finance.fin.lender') }}</th><th class="u4-num">{{ t('immo.finance.fin.amount') }}</th><th class="u4-num">{{ t('immo.finance.fin.rate') }}</th>
                            <th class="u4-num">{{ t('immo.finance.fin.fixed') }}</th><th class="u4-num">{{ t('immo.finance.fin.instalment') }}</th><th class="u4-num">{{ t('immo.finance.fin.total_cost') }}</th>
                            <th class="u4-num">{{ t('immo.finance.fin.rest') }}</th><th>{{ t('immo.finance.fin.valid') }}</th>
                        </tr>
                    </thead>
                    <tbody>
                        <tr v-for="o in offers" :key="o.offer_id">
                            <td><v-icon v-if="o.offer_id === best" icon="mdi-trophy-outline" size="small" /> {{ o.rank }}</td>
                            <td><immo-ref-link entity_type="party" :entity_id="o.lender_party_id" /></td>
                            <td class="u4-num">{{ formatMoney(o.loan_amount) }}</td>
                            <td class="u4-num">{{ formatPercent(o.nominal_rate_pct) }}</td>
                            <td class="u4-num">{{ o.fixed_years }}</td>
                            <td class="u4-num">{{ formatMoney(o.instalment_monthly) }}</td>
                            <td class="u4-num">{{ formatMoney(o.total_cost_over_fixed) }}</td>
                            <td class="u4-num">{{ formatMoney(o.remaining_debt_at_fixed_end) }}</td>
                            <td :class="{ 'u4-muted': o.expired }">{{ formatDate(o.valid_until) }}<template v-if="o.expired"> ({{ t('immo.finance.fin.expired') }})</template></td>
                        </tr>
                    </tbody>
                </table>
            </div>
            <p class="u4-note">{{ t('immo.finance.fin.note') }}</p>
        </section-card>

        <v-dialog v-model="form_open" max-width="560" :fullscreen="display.xs.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.fin.add') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="form_open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <immo-field v-model="form.lender_party_id" :column="lender_column" entity="financing_offers_immo" :label_text="t('immo.finance.fin.lender')" :error="errors.lender_party_id" />
                    <div class="u4-fields">
                        <v-text-field v-model="form.loan_amount" type="number" min="0" step="1000" :label="t('immo.finance.fin.amount')" suffix="€" :error-messages="errors.loan_amount" />
                        <v-text-field v-model="form.nominal_rate_pct" type="number" min="0" step="0.01" :label="t('immo.finance.fin.rate')" suffix="%" />
                        <v-text-field v-model="form.fixed_years" type="number" min="1" :label="t('immo.finance.fin.fixed')" />
                        <v-text-field v-model="form.repayment_pct" type="number" min="0" step="0.1" :label="t('immo.finance.fin.repayment')" suffix="%" />
                        <v-text-field v-model="form.special_repayment_pct" type="number" min="0" step="1" :label="t('immo.finance.fin.special')" suffix="%" />
                        <v-text-field v-model="form.fee_amount" type="number" min="0" :label="t('immo.finance.fin.fee')" suffix="€" />
                        <v-text-field v-model="form.valid_until" type="date" :label="t('immo.finance.fin.valid')" />
                    </div>
                    <v-alert v-if="form_error" type="error" variant="tonal" density="compact">{{ store.errorText(form_error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="form_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="saving" :disabled="!form.loan_amount || !form.nominal_rate_pct" @click="save">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { onMounted, reactive, ref, computed } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import ImmoField from '../immo-field.vue'
import ImmoRefLink from '../immo-ref-link.vue'
import { compact, num } from './finance-util.js'
import './finance.css'

const props = defineProps({ prospect_id: { type: [Number, String], required: true } })
const { t } = useI18n()
const store = immoStore()
const display = useDisplay()

const offers = ref([])
const best = ref(null)
const loading = ref(false)
const error = ref(null)
const form_open = ref(false)
const saving = ref(false)
const form_error = ref(null)
const errors = reactive({})
const lender_column = computed(() => ({ name: 'lender_party_id', kind: 'reference', required: false, ref: { type: 'table', entity: 'parties_immo' }, label: t('immo.finance.fin.lender') }))
const blank = () => ({ lender_party_id: null, loan_amount: '', nominal_rate_pct: '', fixed_years: 10, repayment_pct: 2, special_repayment_pct: '', fee_amount: '', valid_until: '' })
const form = reactive(blank())

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('compareImmoFinancing', { prospect_id: Number(props.prospect_id) })
        offers.value = res.offers || []
        best.value = res.best_offer_id
    } catch (e) { error.value = e } finally { loading.value = false }
}
function open_form() { Object.assign(form, blank()); form_error.value = null; Object.keys(errors).forEach(k => delete errors[k]); form_open.value = true }

async function save() {
    saving.value = true
    form_error.value = null
    try {
        const pid = Number(props.prospect_id)
        const inq = await store.immoCall('entityList', { entity: 'financing_inquiries_immo', filter: { prospect_id: pid }, limit: 1, sort: 'id' })
        const inquiry_id = inq.rows?.[0]?.key ?? (await store.immoCall('entitySave', { entity: 'financing_inquiries_immo', values: { prospect_id: pid } })).key
        const values = compact({
            inquiry_id, lender_party_id: form.lender_party_id, status_code: 'received', offered_on: new Date().toISOString().slice(0, 10),
            loan_amount: num(form.loan_amount), nominal_rate_pct: num(form.nominal_rate_pct), fixed_years: num(form.fixed_years), repayment_pct: num(form.repayment_pct),
            special_repayment_pct: num(form.special_repayment_pct), fee_amount: num(form.fee_amount), valid_until: form.valid_until,
        })
        await store.immoCall('entitySave', { entity: 'financing_offers_immo', values })
        form_open.value = false
        await load()
    } catch (e) {
        form_error.value = e
        Object.assign(errors, store.fieldErrors(e))
    } finally { saving.value = false }
}
onMounted(load)
</script>
