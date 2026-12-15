<!-- src/features/immo/components/finance/tax-property.vue -->
<!-- Grundsteuer: Bescheide mit Raten und Einspruchsfrist; Bescheid erfassen erzeugt die Raten in der Datenbank -->
<template>
    <div class="u4-stack">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <div class="u4-row u4-row--end">
            <v-btn class="u4-labelled" v-if="store.can('finance.write')" size="small" variant="tonal" prepend-icon="mdi-plus" @click="open_form">{{ t('immo.finance.ptax.add') }}</v-btn>
        </div>
        <div v-if="!assessments.length && !loading" class="u4-empty"><v-icon size="x-large">mdi-city-variant-outline</v-icon><p>{{ t('immo.finance.ptax.empty') }}</p><p class="u4-small">{{ t('immo.finance.ptax.empty_hint') }}</p></div>
        <ul class="u4-card-list">
            <li v-for="a in assessments" :key="a.id" class="u4-card">
                <div class="u4-row">
                    <immo-ref-link entity_type="plot" :entity_id="a.plot_id" class="u4-card__title u4-grow" />
                    <span>{{ formatMoney(a.annual_amount) }} / {{ t('immo.finance.ptax.year') }}</span>
                </div>
                <span class="u4-small u4-muted">
                    {{ catLabel('property_tax_kinds_immo', a.tax_kind_code) }} · {{ t('immo.finance.ptax.valid_from', { date: formatDate(a.valid_from) }) }}
                    <template v-if="a.hebesatz_pct"> · {{ t('immo.finance.ptax.hebesatz', { n: formatNumber(a.hebesatz_pct, 0) }) }}</template>
                </span>
                <span v-if="a.objection_deadline" class="u4-small" :class="{ 'u4-ptax__late': late(a.objection_deadline) }"><v-icon icon="mdi-gavel" size="x-small" /> {{ t('immo.finance.ptax.objection', { date: formatDate(a.objection_deadline) }) }}</span>
                <div class="u4-table-wrap">
                    <table class="u4-table">
                        <thead><tr><th>{{ t('immo.finance.ptax.due') }}</th><th class="u4-num">{{ t('immo.finance.dep.amount') }}</th><th>{{ t('immo.finance.dep.state') }}</th></tr></thead>
                        <tbody>
                            <tr v-for="i in a.installments" :key="i.id">
                                <td>{{ formatDate(i.due_on) }}</td><td class="u4-num">{{ formatMoney(i.amount) }}</td>
                                <td><span class="u4-dot" :class="i.paid_on ? 'u4-dot--green' : late(i.due_on) ? 'u4-dot--red' : 'u4-dot--yellow'" />{{ i.paid_on ? t('immo.finance.ptax.paid', { date: formatDate(i.paid_on) }) : t('immo.finance.ptax.open') }}</td>
                            </tr>
                        </tbody>
                    </table>
                </div>
            </li>
        </ul>
        <p class="u4-note u4-note--legal">{{ t('immo.finance.ptax.legal') }}</p>

        <v-dialog v-model="form_open" max-width="560" :fullscreen="display.xs.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.ptax.add') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="form_open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <immo-field v-model="form.plot_id" :column="plot_column" entity="property_tax_assessments_immo" :label_text="t('immo.finance.ptax.plot')" :error="errors.plot_id" />
                    <div class="u4-fields">
                        <v-text-field v-model="form.annual_amount" type="number" min="0" step="0.01" :label="t('immo.finance.ptax.annual')" suffix="€" :error-messages="errors.annual_amount" />
                        <v-text-field v-model="form.valid_from" type="date" :label="t('immo.finance.ptax.from')" />
                        <v-text-field v-model="form.hebesatz_pct" type="number" min="0" :label="t('immo.finance.ptax.hebesatz_label')" suffix="%" />
                        <v-text-field v-model="form.file_ref" :label="t('immo.finance.ptax.file_ref')" />
                        <v-text-field v-model="form.objection_deadline" type="date" :label="t('immo.finance.ptax.objection_label')" />
                    </div>
                    <v-alert v-if="form_error" type="error" variant="tonal" density="compact">{{ store.errorText(form_error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="form_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!form.plot_id || !form.annual_amount" @click="save">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { reactive, ref, watch, computed } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoField from '../immo-field.vue'
import ImmoRefLink from '../immo-ref-link.vue'
import { compact, daysUntil, num } from './finance-util.js'
import './finance.css'

const props = defineProps({ year: { type: Number, required: true } })
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const assessments = ref([])
const loading = ref(false)
const error = ref(null)
const form_open = ref(false)
const form_error = ref(null)
const errors = reactive({})
const plot_column = computed(() => ({ name: 'plot_id', kind: 'reference', required: true, ref: { type: 'table', entity: 'plots_immo' }, label: t('immo.finance.ptax.plot') }))
const form = reactive({ plot_id: null, annual_amount: '', valid_from: '', hebesatz_pct: '', file_ref: '', objection_deadline: '' })

const late = date => { const d = daysUntil(date); return d !== null && d < 0 }

async function load() {
    loading.value = true
    error.value = null
    try { assessments.value = (await store.immoCall('getImmoPropertyTax', { year: props.year })).assessments || [] } catch (e) { error.value = e } finally { loading.value = false }
}
function open_form() { Object.assign(form, { plot_id: null, annual_amount: '', valid_from: `${props.year}-01-01`, hebesatz_pct: '', file_ref: '', objection_deadline: '' }); form_error.value = null; form_open.value = true }
async function save() {
    form_error.value = null
    try {
        await store.immoCall('saveImmoPropertyTax', { assessment: compact({ ...form, annual_amount: num(form.annual_amount), hebesatz_pct: num(form.hebesatz_pct), tax_kind_code: 'grundsteuer_b' }) })
        form_open.value = false
        await load()
    } catch (e) { form_error.value = e; Object.assign(errors, store.fieldErrors(e)) }
}
watch(() => props.year, load, { immediate: true })
</script>

<style scoped>
.u4-ptax__late { color: rgb(var(--v-theme-error)); }
</style>
