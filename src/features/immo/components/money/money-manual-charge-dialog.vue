<!-- src/features/immo/components/money/money-manual-charge-dialog.vue -->
<!--
    Manuelle Sollstellung (z. B. Schlüsselersatz, Nachzahlung, Mahngebühr, Reparaturumlage) auf einem Vertrag.
    Props: modelValue, contract_id (optional, sonst Auswahl), contract_label
-->
<template>
    <v-dialog :model-value="modelValue" max-width="560" :fullscreen="display.smAndDown.value" @update:model-value="$emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.money.manual.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="$emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <money-contract-picker v-model="form.contract_id" :initial="initial" :disabled="!!contract_id" />
                <v-select v-model="form.charge_kind_code" :items="kind_items" :label="t('immo.money.manual.kind')" />
                <v-row density="compact">
                    <v-col cols="6"><v-text-field v-model="form.period_from" type="date" :label="t('immo.money.manual.from')" /></v-col>
                    <v-col cols="6"><v-text-field v-model="form.period_to" type="date" :label="t('immo.money.manual.to')" /></v-col>
                    <v-col cols="6"><v-text-field v-model="form.due_date" type="date" :label="t('immo.money.manual.due')" /></v-col>
                    <v-col cols="6"><v-text-field v-model="form.gross_amount" type="number" step="0.01" :label="t('immo.money.manual.gross')" /></v-col>
                </v-row>
                <v-text-field v-model="form.note" :label="t('immo.money.manual.note')" />
                <p class="immo-money-mc__law">{{ t('immo.money.manual.law') }}</p>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" :loading="busy" :disabled="!ready" @click="save">{{ t('immo.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useDisplay } from 'vuetify'
import MoneyContractPicker from './money-contract-picker.vue'
import { catItems } from '../../composables/useImmoCatalog.js'
import { parseAmount, todayIso, useMoneyRun } from '../../composables/useMoney.js'

const props = defineProps({ modelValue: Boolean, contract_id: { type: Number, default: null }, contract_label: { type: String, default: '' } })
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const { busy, run } = useMoneyRun()
const form = reactive({ contract_id: null, charge_kind_code: null, period_from: '', period_to: '', due_date: '', gross_amount: '', note: '' })
const initial = computed(() => (props.contract_id ? [{ key: props.contract_id, label: props.contract_label || '#' + props.contract_id }] : []))
// manuell sinnvolle Arten: Einnahme- und Gebührenarten, keine Kaution (läuft über die Kaution)
const kind_items = computed(() => catItems('charge_kinds_immo'))
const ready = computed(() => form.contract_id && form.charge_kind_code && form.period_from && form.period_to && parseAmount(form.gross_amount) !== null)

watch(() => props.modelValue, (open) => {
    if (!open) return
    Object.assign(form, { contract_id: props.contract_id, charge_kind_code: null, period_from: todayIso(), period_to: todayIso(), due_date: todayIso(), gross_amount: '', note: '' })
})
async function save() {
    const payload = { contract_id: form.contract_id, charge_kind_code: form.charge_kind_code, period_from: form.period_from, period_to: form.period_to, due_date: form.due_date || form.period_from, gross_amount: parseAmount(form.gross_amount), note: form.note || undefined }
    const res = await run('immo_api_manual_charge_save', payload, t('immo.money.manual.done'))
    if (res) { emit('saved', res); emit('update:modelValue', false) }
}
</script>

<style scoped>
.immo-money-mc__law { margin: 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
</style>
