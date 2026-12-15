<!-- src/features/immo/components/finance/loan-events.vue -->
<!-- Ereignisse eines Darlehens (Sondertilgung, Zinsänderung, Prolongation ...) mit Anzeige des Sondertilgungsrechts -->
<template>
    <div class="u4-stack">
        <div v-if="special" class="u4-note">
            <template v-if="special.allowed">{{ t('immo.finance.event.window_open', { n: formatMoney(special.allowance), fee: special.fee_pct ? formatPercent(special.fee_pct) : t('immo.finance.event.no_fee') }) }}</template>
            <template v-else>{{ t('immo.finance.event.window_closed') }}</template>
            <span v-if="special.rule_text"> {{ special.rule_text }}</span>
        </div>
        <div class="u4-row u4-row--end"><v-btn class="u4-labelled" v-if="store.can('finance.write')" size="small" variant="tonal" prepend-icon="mdi-plus" @click="open_form">{{ t('immo.finance.event.add') }}</v-btn></div>
        <div v-if="!events.length" class="u4-empty"><p>{{ t('immo.finance.event.empty') }}</p></div>
        <div v-else class="u4-table-wrap">
            <table class="u4-table">
                <thead><tr><th>{{ t('immo.finance.event.date') }}</th><th>{{ t('immo.finance.event.type') }}</th><th class="u4-num">{{ t('immo.finance.dep.amount') }}</th><th>{{ t('immo.finance.prospect.note') }}</th></tr></thead>
                <tbody><tr v-for="e in events" :key="e.id"><td>{{ formatDate(e.event_date) }}</td><td>{{ catLabel('loan_event_types_immo', e.event_type_code) }}<span v-if="e.is_planned" class="u4-muted u4-small"> ({{ t('immo.finance.event.planned') }})</span></td><td class="u4-num">{{ formatMoney(e.amount) }}</td><td>{{ e.note }}</td></tr></tbody>
            </table>
        </div>

        <v-dialog v-model="form_open" max-width="520" :fullscreen="display.xs.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.event.add') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="form_open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <v-select v-model="form.event_type_code" :items="type_items" :label="t('immo.finance.event.type')" />
                    <div class="u4-fields">
                        <v-text-field v-model="form.event_date" type="date" :label="t('immo.finance.event.date')" />
                        <v-text-field v-model="form.amount" type="number" min="0" step="100" :label="t('immo.finance.dep.amount')" suffix="€" />
                    </div>
                    <v-checkbox v-model="form.is_planned" :label="t('immo.finance.event.planned')" hide-details color="primary" />
                    <v-textarea v-model="form.note" rows="2" :label="t('immo.finance.prospect.note')" />
                    <v-alert v-if="form_error" type="error" variant="tonal" density="compact">{{ store.errorText(form_error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="form_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!form.event_type_code || !form.event_date" @click="save">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { compact, num, today } from './finance-util.js'
import './finance.css'

const props = defineProps({ loan_id: { type: [Number, String], required: true }, events: { type: Array, default: () => [] } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const special = ref(null)
const form_open = ref(false)
const form_error = ref(null)
const form = reactive({ event_type_code: 'special_repayment', event_date: '', amount: '', is_planned: false, note: '' })
const type_items = computed(() => catItems('loan_event_types_immo'))

async function load() {
    try { special.value = await store.immoCall('getImmoLoanSpecialWindow', { loan_id: Number(props.loan_id) }) } catch { special.value = null }
}
function open_form() { Object.assign(form, { event_type_code: 'special_repayment', event_date: today(), amount: '', is_planned: false, note: '' }); form_error.value = null; form_open.value = true }
async function save() {
    form_error.value = null
    try {
        await store.immoCall('addImmoLoanEvent', { loan_id: Number(props.loan_id), ...compact({ event_type_code: form.event_type_code, event_date: form.event_date, amount: num(form.amount), is_planned: form.is_planned || null, note: form.note }) })
        form_open.value = false
        emit('changed')
        load()
    } catch (e) { form_error.value = e }
}
onMounted(load)
</script>
