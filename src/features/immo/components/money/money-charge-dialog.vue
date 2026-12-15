<!-- src/features/immo/components/money/money-charge-dialog.vue -->
<!--
    Eine Sollstellung stornieren (Fehler, falsche Anlage) oder ausbuchen (Forderung ist nicht mehr einbringlich).
    Beides braucht eine Begründung; Ausbuchen auch einen Grund aus dem Katalog, optional einen Teilbetrag.
    Rechtsbezug Ausbuchen: § 397 BGB (Erlass), § 195 ff. BGB (Verjährung) – siehe Hinweis im Dialog.
    Props: modelValue, mode ('cancel'|'writeoff'), charge { id, label, open }
-->
<template>
    <v-dialog :model-value="modelValue" max-width="520" @update:model-value="$emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t(`immo.money.charge.${mode}_title`) }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="$emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="immo-money-cd__what">{{ charge?.label }}</p>
                <v-select v-if="mode === 'writeoff'" v-model="reason_code" :items="reason_items" :label="t('immo.money.charge.reason_code')" />
                <v-text-field v-if="mode === 'writeoff'" v-model="amount" type="number" step="0.01" min="0" :label="t('immo.money.charge.writeoff_amount')" :hint="t('immo.money.charge.writeoff_amount_hint', { open: formatMoney(charge?.open) })" persistent-hint />
                <v-textarea v-model="reason" rows="2" auto-grow :label="t('immo.money.reason')" :error-messages="errors.reason" autofocus />
                <p class="immo-money-cd__law">{{ t(`immo.money.charge.${mode}_law`) }}</p>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" :loading="busy" :disabled="!reason.trim() || reason.trim().length < 3" @click="submit">{{ t(`immo.money.charge.${mode}_go`) }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { formatMoney } from '../../composables/useImmoFormat.js'
import { catItems } from '../../composables/useImmoCatalog.js'
import { parseAmount, useMoneyRun } from '../../composables/useMoney.js'

const props = defineProps({ modelValue: Boolean, mode: { type: String, default: 'cancel' }, charge: { type: Object, default: null } })
const emit = defineEmits(['update:modelValue', 'done'])
const { t } = useI18n()
const { store, busy, run } = useMoneyRun()
const reason = ref('')
const reason_code = ref('other')
const amount = ref('')
const errors = reactive({})
const reason_items = computed(() => catItems('write_off_reasons_immo'))

watch(() => props.modelValue, (open) => { if (open) { reason.value = ''; amount.value = ''; reason_code.value = 'other'; errors.reason = '' } })

async function submit() {
    const payload = { charge_id: props.charge.id, reason: reason.value.trim() }
    let fn = 'immo_api_charge_cancel'
    if (props.mode === 'writeoff') {
        fn = 'immo_api_charge_write_off'
        payload.reason_code = reason_code.value
        if (parseAmount(amount.value) > 0) payload.amount = parseAmount(amount.value)
    }
    const res = await run(fn, payload, t(`immo.money.charge.${props.mode}_done`))
    if (res) { emit('done', res); emit('update:modelValue', false) }
}
</script>

<style scoped>
.immo-money-cd__what { margin: 0 0 var(--oserp-gap); font-weight: 600; }
.immo-money-cd__law { margin: 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
</style>
