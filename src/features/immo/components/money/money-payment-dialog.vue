<!-- src/features/immo/components/money/money-payment-dialog.vue -->
<!--
    Zahlung zuordnen (von Hand): Vertrag suchen, Zahler (Mieter, Amt, Dritter), offene Posten mit Betragsfeldern
    (vorbelegt aus dem Plan der Datenbank), Rest (Guthaben, offen lassen, zurückweisen), Sammelzahlung auf mehrere Verträge.
    Vorschau und Buchung laufen über previewImmoPayment, assignImmoPaymentManually und bookImmoPayment (parts).
-->
<template>
    <v-dialog :model-value="modelValue" max-width="860" scrollable :fullscreen="display.smAndDown.value" @update:model-value="$emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center immo-money-pd__title">{{ t('immo.money.assign.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="$emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <div v-if="tx" class="immo-money-pd__tx">
                    <strong><money-amount :value="tx.amount" /></strong>
                    <span>{{ formatDate(tx.transdate) }} · {{ tx.remote_name || t('immo.money.bank.unknown_payer') }}</span>
                    <span class="immo-money-pd__purpose">{{ tx.purpose }}</span>
                </div>

                <v-btn-toggle v-model="mode" mandatory density="compact" variant="outlined" divided class="immo-money-pd__mode">
                    <v-btn value="single" size="small">{{ t('immo.money.assign.single') }}</v-btn>
                    <v-btn value="multi" size="small">{{ t('immo.money.assign.multi') }}</v-btn>
                </v-btn-toggle>

                <template v-if="mode === 'single'">
                    <v-row density="compact">
                        <v-col cols="12" md="7">
                            <money-contract-picker v-model="contract_id" :initial="initial_items" autofocus />
                        </v-col>
                        <v-col cols="12" md="5">
                            <v-select v-model="payer_role" :items="payer_items" :label="t('immo.money.assign.payer')" />
                        </v-col>
                    </v-row>
                    <p v-if="payer_role !== 'tenant'" class="immo-money-pd__hint">{{ t('immo.money.assign.third_hint') }}</p>

                    <v-progress-linear v-if="loading" indeterminate />
                    <template v-if="contract_id && !loading">
                        <v-alert v-if="!items.length" type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.money.assign.no_open') }}</v-alert>
                        <div v-if="items.length" class="immo-money-pd__pick">
                            <span>{{ t('immo.money.assign.pick_hint') }}</span>
                            <v-btn size="small" variant="text" prepend-icon="mdi-checkbox-multiple-blank-outline" @click="clearAmounts">{{ t('immo.money.assign.clear') }}</v-btn>
                        </div>
                        <v-table v-if="items.length" density="compact" fixed-header height="320" class="immo-money-pd__open">
                            <thead>
                                <tr>
                                    <th class="immo-money-pd__check" />
                                    <th>{{ t('immo.money.plan.item') }}</th>
                                    <th class="text-end">{{ t('immo.money.plan.due') }}</th>
                                    <th class="text-end">{{ t('immo.money.account.open') }}</th>
                                    <th class="text-end">{{ t('immo.money.plan.ist') }}</th>
                                </tr>
                            </thead>
                            <tbody>
                                <tr v-for="it in sorted_items" :key="it.charge_id" :class="{ 'immo-money-pd__row--on': isPicked(it) }">
                                    <td class="immo-money-pd__check"><v-checkbox-btn :model-value="isPicked(it)" density="compact" :aria-label="kindLabel(it.kind) + ' ' + formatDate(it.due_date)" @update:model-value="togglePick(it, $event)" /></td>
                                    <td>{{ kindLabel(it.kind) }}</td>
                                    <td class="text-end">{{ formatDate(it.due_date) }} <span v-if="it.days_overdue > 0" class="immo-money-pd__late">({{ t('immo.money.days_late', { n: it.days_overdue }) }})</span></td>
                                    <td class="text-end"><money-amount :value="it.open" /></td>
                                    <td class="text-end"><v-text-field v-model="amounts[it.charge_id]" density="compact" hide-details type="number" step="0.01" min="0" class="immo-money-pd__input" :aria-label="t('immo.money.plan.ist')" @update:model-value="schedulePreview" /></td>
                                </tr>
                            </tbody>
                        </v-table>
                        <v-row density="compact" class="mt-1">
                            <v-col cols="12" md="7">
                                <v-select v-model="remainder" :items="remainder_items" :label="t('immo.money.assign.remainder')" />
                            </v-col>
                            <v-col cols="12" md="5" class="immo-money-pd__sum">
                                <div>{{ t('immo.money.assign.allocated') }}: <money-amount :value="allocated" /></div>
                                <div :class="{ 'immo-money-pd__warn': rest_amount > 0.004 }">{{ t('immo.money.assign.rest') }}: <money-amount :value="rest_amount" /></div>
                            </v-col>
                        </v-row>
                        <money-plan-table v-if="plan" :plan="plan" />
                        <details v-if="legs.length" class="immo-money-pd__legs">
                            <summary>{{ t('immo.money.assign.legs') }}</summary>
                            <v-table density="compact">
                                <tbody>
                                    <tr v-for="(g, i) in legs" :key="i"><td>{{ legLabel(g.role) }}</td><td>{{ g.accno }}</td><td class="text-end"><money-amount :value="g.amount" /></td></tr>
                                </tbody>
                            </v-table>
                            <p class="immo-money-pd__hint">{{ t('immo.money.assign.legs_hint') }}</p>
                        </details>
                        <p class="immo-money-pd__law">{{ t('immo.money.assign.law') }}</p>
                    </template>
                </template>

                <template v-else>
                    <p class="immo-money-pd__hint">{{ t('immo.money.assign.multi_hint') }}</p>
                    <div v-for="(p, i) in parts" :key="i" class="immo-money-pd__part">
                        <money-contract-picker v-model="p.contract_id" class="immo-money-pd__part-contract" />
                        <v-text-field v-model="p.amount" type="number" step="0.01" min="0" :label="t('immo.money.assign.part_amount')" class="immo-money-pd__part-amount" />
                        <v-btn icon="mdi-close" variant="text" size="small" :aria-label="t('immo.remove')" @click="parts.splice(i, 1)" />
                    </div>
                    <v-btn size="small" variant="tonal" prepend-icon="mdi-plus" @click="parts.push({ contract_id: null, amount: '' })">{{ t('immo.money.assign.add_part') }}</v-btn>
                    <p class="immo-money-pd__sum" :class="{ 'immo-money-pd__warn': Math.abs(multi_rest) > 0.004 }">{{ t('immo.money.assign.rest') }}: <money-amount :value="multi_rest" /></p>
                    <v-select v-model="payer_role" :items="payer_items" :label="t('immo.money.assign.payer')" />
                </template>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-check" :loading="busy" :disabled="!can_book" @click="book">{{ t('immo.money.book') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useDisplay } from 'vuetify'
import MoneyAmount from './money-amount.vue'
import MoneyPlanTable from './money-plan-table.vue'
import MoneyContractPicker from './money-contract-picker.vue'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catItems } from '../../composables/useImmoCatalog.js'
import { kindLabel, parseAmount, round2, useMoneyRun } from '../../composables/useMoney.js'

const props = defineProps({
    modelValue: Boolean,
    tx: { type: Object, default: null },              // { bank_transaction_id, amount, transdate, remote_name, purpose }
    initial_contract: { type: Number, default: null },
    initial_label: { type: String, default: '' },
})
const emit = defineEmits(['update:modelValue', 'booked'])
const { t, te } = useI18n()
const legLabel = (role) => (te(`immo.money.leg.${role}`) ? t(`immo.money.leg.${role}`) : kindLabel(role))
const display = useDisplay()
const { store, busy, run } = useMoneyRun()

const mode = ref('single')
const contract_id = ref(null)
const payer_role = ref('tenant')
const remainder = ref('credit')
const items = ref([])
const amounts = reactive({})
const plan = ref(null)
const legs = ref([])
const loading = ref(false)
const parts = ref([{ contract_id: null, amount: '' }, { contract_id: null, amount: '' }])
const initial_items = computed(() => (props.initial_contract ? [{ key: props.initial_contract, label: props.initial_label || ('#' + props.initial_contract) }] : []))
const payer_items = computed(() => catItems('payer_roles_immo').filter(i => i.value !== 'landlord'))
const remainder_items = computed(() => catItems('remainder_handlings_immo'))
const tx_amount = computed(() => Math.abs(Number(props.tx?.amount || 0)))
const allocated = computed(() => round2(Object.values(amounts).reduce((s, v) => s + (parseAmount(v) || 0), 0)))
const rest_amount = computed(() => round2(tx_amount.value - allocated.value))
const multi_rest = computed(() => round2(tx_amount.value - parts.value.reduce((s, p) => s + (parseAmount(p.amount) || 0), 0)))
const can_book = computed(() => (mode.value === 'single'
    ? !!contract_id.value && !!props.tx && (allocated.value > 0 || remainder.value !== 'refuse')
    : parts.value.some(p => p.contract_id && parseAmount(p.amount) > 0) && multi_rest.value >= -0.004))

// Posten von Hand wählen: Haken setzt den offenen Betrag (höchstens den noch nicht verteilten Rest), Haken weg leert die Zeile.
// Die Posten des Monats der Zahlung stehen oben, die übrigen nach Abstand dazu.
const sorted_items = computed(() => {
    const ref_day = new Date(props.tx?.transdate || Date.now()).getTime() + 5 * 86400000
    return [...items.value].sort((a, b) => Math.abs(new Date(a.due_date).getTime() - ref_day) - Math.abs(new Date(b.due_date).getTime() - ref_day) || a.charge_id - b.charge_id)
})
const isPicked = (it) => (parseAmount(amounts[it.charge_id]) || 0) > 0
function togglePick(it, on) {
    if (on) {
        const open = Number(it.open) || 0
        const rest = rest_amount.value
        amounts[it.charge_id] = String(round2(rest > 0.004 ? Math.min(open, rest) : open))
    } else {
        delete amounts[it.charge_id]
    }
    schedulePreview()
}
function clearAmounts() {
    for (const k of Object.keys(amounts)) delete amounts[k]
    schedulePreview()
}

function lines() {
    return Object.entries(amounts).map(([charge_id, v]) => ({ charge_id: Number(charge_id), amount: parseAmount(v) || 0 })).filter(l => l.amount > 0)
}

async function load() {
    if (!contract_id.value || !props.tx) return
    loading.value = true
    try {
        const [open, prev] = await store.immoBatch([
            { fn: 'immo_api_open_items', payload: { contract_id: contract_id.value } },
            { fn: 'immo_api_payment_preview', payload: { bank_transaction_id: props.tx.bank_transaction_id, contract_id: contract_id.value, payer_role: payer_role.value } },
        ])
        items.value = (open.contracts?.[0]?.items) || []
        for (const k of Object.keys(amounts)) delete amounts[k]
        for (const l of prev.plan?.lines || []) if (l.charge_id) amounts[l.charge_id] = String(l.amount)
        plan.value = prev.plan
        legs.value = prev.legs || []
    } catch (e) {
        store.showError(e)
    } finally {
        loading.value = false
    }
}
let timer = null
function schedulePreview() {
    clearTimeout(timer)
    timer = setTimeout(async () => {
        if (!contract_id.value) return
        try {
            const r = await store.immoCall('immo_api_payment_preview', { bank_transaction_id: props.tx.bank_transaction_id, contract_id: contract_id.value, payer_role: payer_role.value, lines: lines() })
            plan.value = r.plan
            legs.value = r.legs || []
        } catch (e) { store.showError(e) }
    }, 350)
}

async function book() {
    let res
    if (mode.value === 'single') {
        res = await run('immo_api_payment_assign', { bank_transaction_id: props.tx.bank_transaction_id, contract_id: contract_id.value, lines: lines(), payer_role: payer_role.value, remainder: remainder.value }, t('immo.money.booked'))
    } else {
        const list = parts.value.filter(p => p.contract_id && parseAmount(p.amount) > 0).map(p => ({ contract_id: p.contract_id, amount: parseAmount(p.amount) }))
        res = await run('immo_api_payment_book', { bank_transaction_id: props.tx.bank_transaction_id, parts: list, payer_role: payer_role.value }, t('immo.money.booked'))
    }
    if (res) {
        emit('booked', res)
        emit('update:modelValue', false)
    }
}

watch(() => props.modelValue, (open) => {
    if (!open) return
    mode.value = 'single'
    payer_role.value = 'tenant'
    remainder.value = 'credit'
    items.value = []
    plan.value = null
    legs.value = []
    parts.value = [{ contract_id: null, amount: '' }, { contract_id: null, amount: '' }]
    contract_id.value = props.initial_contract
    if (props.initial_contract) load()
})
watch(contract_id, (id, old) => { if (props.modelValue && id && id !== old) load(); if (!id) { items.value = []; plan.value = null; legs.value = [] } })
watch(payer_role, () => { if (props.modelValue && contract_id.value) schedulePreview() })
</script>

<style scoped>
.immo-money-pd__tx { display: flex; flex-wrap: wrap; align-items: baseline; gap: var(--oserp-gap); padding: var(--oserp-gap); margin-bottom: var(--oserp-gap); background: var(--oserp-surface-soft); border-radius: var(--oserp-radius-sm); }
.immo-money-pd__purpose { flex-basis: 100%; color: var(--oserp-text-muted); font-size: 0.875rem; word-break: break-word; }
.immo-money-pd__mode { margin-bottom: var(--oserp-gap); }
.immo-money-pd__hint { margin: 0 0 var(--oserp-gap); font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-money-pd__law { margin: var(--oserp-gap) 0 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-pd__input { max-width: 130px; margin-left: auto; }
.immo-money-pd__late { font-size: 0.8125rem; color: rgb(var(--v-theme-error)); }
.immo-money-pd__open { margin-bottom: var(--oserp-gap); }
.immo-money-pd__pick { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: var(--oserp-gap-sm); font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-money-pd__check { width: 44px; padding-right: 0 !important; }
.immo-money-pd__row--on { background: var(--oserp-surface-soft); }
.immo-money-pd__sum { font-size: 0.9375rem; }
.immo-money-pd__warn { color: rgb(var(--v-theme-warning)); }
.immo-money-pd__legs { margin-top: var(--oserp-gap); }
.immo-money-pd__part { display: flex; align-items: flex-start; gap: var(--oserp-gap-sm); }
.immo-money-pd__part-contract { flex: 1 1 auto; }
.immo-money-pd__part-amount { flex: 0 0 140px; }
</style>
