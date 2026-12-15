<!-- src/features/immo/components/money/money-plan-dialog.vue -->
<!--
    Zahlungsvereinbarung: Raten, Stundung oder Kostenübernahme durch Dritte (Amt) für gewählte offene Posten.
    Die Raten werden von der Datenbank berechnet (letzte Rate gleicht Rundung aus). Verfallklausel und Unterschrift des Schuldners
    sind Teil der Vereinbarung; ohne Unterschrift bleibt sie ein Entwurf.
    Props: modelValue, contract_id
-->
<template>
    <v-dialog :model-value="modelValue" max-width="680" scrollable :fullscreen="display.smAndDown.value" @update:model-value="$emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.money.plan_dialog.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="$emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <template v-if="!result">
                    <v-select v-model="form.kind_code" :items="kind_items" :label="t('immo.money.plan_dialog.kind')" />
                    <p class="immo-money-pl__label">{{ t('immo.money.plan_dialog.items') }}</p>
                    <v-progress-linear v-if="loading" indeterminate />
                    <v-alert v-else-if="!items.length" type="info" variant="tonal" density="compact">{{ t('immo.money.assign.no_open') }}</v-alert>
                    <v-table v-else density="compact">
                        <tbody>
                            <tr v-for="it in items" :key="it.charge_id">
                                <td><v-checkbox v-model="chosen" :value="it.charge_id" hide-details density="compact" :aria-label="kindLabel(it.kind)" /></td>
                                <td>{{ kindLabel(it.kind) }}</td>
                                <td>{{ formatDate(it.due_date) }}</td>
                                <td class="text-end"><money-amount :value="it.open" /></td>
                            </tr>
                        </tbody>
                    </v-table>
                    <p class="immo-money-pl__sum">{{ t('immo.money.plan_dialog.sum') }}: <money-amount :value="chosen_sum" /></p>
                    <v-row density="compact">
                        <v-col cols="6"><v-text-field v-model="form.installments" type="number" min="1" max="120" :label="t('immo.money.plan_dialog.installments')" :disabled="form.kind_code === 'deferral'" /></v-col>
                        <v-col cols="6"><v-text-field v-model="form.first_due" type="date" :label="t('immo.money.plan_dialog.first_due')" /></v-col>
                    </v-row>
                    <v-checkbox v-model="form.signed" :label="t('immo.money.plan_dialog.signed')" hide-details />
                    <v-checkbox v-model="form.forfeits_on_default" :label="t('immo.money.plan_dialog.forfeits')" hide-details />
                    <v-text-field v-model="form.note" :label="t('immo.money.plan_dialog.note')" class="mt-2" />
                </template>
                <template v-else>
                    <v-alert type="success" variant="tonal" class="mb-3">{{ t('immo.money.plan_dialog.created') }}</v-alert>
                    <v-table density="compact">
                        <thead><tr><th>#</th><th>{{ t('immo.money.plan.due') }}</th><th class="text-end">{{ t('immo.money.amount') }}</th></tr></thead>
                        <tbody><tr v-for="s in result.schedule || []" :key="s.seq"><td>{{ s.seq }}</td><td>{{ formatDate(s.due_date) }}</td><td class="text-end"><money-amount :value="s.amount" /></td></tr></tbody>
                    </v-table>
                </template>
                <p class="immo-money-pl__law">{{ t('immo.money.plan_dialog.law') }}</p>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ result ? t('immo.close') : t('immo.cancel') }}</v-btn>
                <v-btn v-if="!result" color="primary" variant="flat" :loading="busy" :disabled="!chosen.length || !form.first_due" @click="save">{{ t('immo.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useDisplay } from 'vuetify'
import MoneyAmount from './money-amount.vue'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catItems } from '../../composables/useImmoCatalog.js'
import { addMonths, kindLabel, monthStart, todayIso, useMoneyRun } from '../../composables/useMoney.js'

const props = defineProps({ modelValue: Boolean, contract_id: { type: Number, default: null } })
const emit = defineEmits(['update:modelValue', 'done'])
const { t } = useI18n()
const display = useDisplay()
const { store, busy, run } = useMoneyRun()
const items = ref([])
const chosen = ref([])
const loading = ref(false)
const result = ref(null)
const form = reactive({ kind_code: 'installments', installments: 3, first_due: '', signed: false, forfeits_on_default: true, note: '' })
const kind_items = computed(() => catItems('payment_plan_kinds_immo'))
const chosen_sum = computed(() => items.value.filter(i => chosen.value.includes(i.charge_id)).reduce((s, i) => s + Number(i.open), 0))

watch(() => props.modelValue, async (open) => {
    if (!open) return
    result.value = null
    Object.assign(form, { kind_code: 'installments', installments: 3, first_due: addMonths(monthStart(todayIso()), 1).slice(0, 8) + '15', signed: false, forfeits_on_default: true, note: '' })
    loading.value = true
    try {
        const res = await store.immoCall('immo_api_open_items', { contract_id: props.contract_id })
        items.value = (res.contracts?.[0]?.items) || []
        chosen.value = items.value.filter(i => i.days_overdue > 0).map(i => i.charge_id)
    } catch (e) { store.showError(e) } finally { loading.value = false }
})
async function save() {
    const p = { contract_id: props.contract_id, kind_code: form.kind_code, charge_ids: chosen.value, installments: form.kind_code === 'deferral' ? 1 : Number(form.installments) || 1, first_due: form.first_due, signed: form.signed, forfeits_on_default: form.forfeits_on_default, note: form.note || undefined }
    const res = await run('immo_api_payment_plan_save', p)
    if (res) { result.value = res; emit('done') }
}
</script>

<style scoped>
.immo-money-pl__label { margin: var(--oserp-gap) 0 var(--oserp-gap-xs); font-weight: 600; }
.immo-money-pl__sum { margin: var(--oserp-gap-sm) 0; }
.immo-money-pl__law { margin: var(--oserp-gap) 0 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
</style>
