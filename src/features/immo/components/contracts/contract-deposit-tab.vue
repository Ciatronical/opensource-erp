<!-- src/features/immo/components/contracts/contract-deposit-tab.vue -->
<!--
    Reiter „Kaution“: Vereinbarung (Art, Höhe, Raten), Anlage (Konto, Verzinsung), Bewegungen (Einzahlung, Zinsgutschrift,
    Rückzahlung, Verrechnung, Korrektur) und Abrechnung bei Auszug. Bewegungen sind unveränderlich; Fehler werden nur durch eine
    Korrekturbuchung mit Begründung berichtigt.
-->
<template>
    <div class="immo-dp">
        <section-card :title="t('immo.contracts.dep.title')" icon="mdi-safe-square-outline">
            <div v-if="!dep" class="immo-dp__empty">
                <v-icon size="large">mdi-safe-square-outline</v-icon>
                <p>{{ t('immo.contracts.dep.none') }}</p>
                <v-btn v-if="can_write" color="primary" variant="flat" prepend-icon="mdi-plus" @click="open_agree">{{ t('immo.contracts.dep.agree') }}</v-btn>
            </div>
            <template v-else>
                <div class="immo-dp__cards">
                    <div class="immo-dp__card"><span class="immo-dp__label">{{ t('immo.contracts.dep.agreed') }}</span><strong>{{ formatMoney(dep.amount_agreed) }}</strong><span class="immo-dp__sub">{{ catLabel('deposit_kinds_immo', dep.deposit_kind_code) }}</span></div>
                    <div class="immo-dp__card"><span class="immo-dp__label">{{ t('immo.contracts.dep.balance') }}</span><strong>{{ formatMoney(dep.balance) }}</strong><span class="immo-dp__sub">{{ t('immo.contracts.dep.paid_in', { amount: formatMoney(dep.paid) }) }}</span></div>
                    <div class="immo-dp__card"><span class="immo-dp__label">{{ t('immo.contracts.dep.open') }}</span><strong>{{ formatMoney(dep.open_to_pay) }}</strong><span class="immo-dp__sub">{{ dep.overdue_amount > 0 ? t('immo.contracts.dep.overdue', { amount: formatMoney(dep.overdue_amount) }) : t('immo.contracts.dep.on_time') }}</span></div>
                    <div class="immo-dp__card"><span class="immo-dp__label">{{ t('immo.contracts.dep.legal_max') }}</span><strong>{{ dep.legal_max_amount === null || dep.legal_max_amount === undefined ? '–' : formatMoney(dep.legal_max_amount) }}</strong><span class="immo-dp__sub">{{ t('immo.contracts.dep.legal_ref') }}</span></div>
                </div>
                <v-alert v-if="dep.over_legal_max" type="error" variant="tonal" density="compact" class="immo-dp__alert">{{ t('immo.contracts.dep.over_max') }}</v-alert>
                <v-alert v-if="dep.limitation_ends_on" type="info" variant="tonal" density="compact" class="immo-dp__alert">{{ t('immo.contracts.dep.limitation', { date: formatDate(dep.limitation_ends_on) }) }}</v-alert>
                <dl class="immo-dp__kv">
                    <dt>{{ t('immo.contracts.dep.account') }}</dt><dd>{{ dep_row?.values?.account_note || (dep_row?.labels?.deposit_account_id) || t('immo.contracts.dep.no_account') }}</dd>
                    <dt>{{ t('immo.contracts.dep.interest') }}</dt><dd>{{ dep_row?.values?.is_interest_bearing ? t('immo.contracts.dep.interest_on', { rate: dep_row.values.interest_rate_pct != null ? formatNumber(dep_row.values.interest_rate_pct, 2) : '–' }) : t('immo.contracts.dep.interest_off') }}</dd>
                    <dt>{{ t('immo.contracts.dep.interest_sum') }}</dt><dd>{{ formatMoney(dep.interest) }}</dd>
                </dl>
                <p v-if="!dep_row?.values?.account_note && !dep_row?.values?.deposit_account_id" class="immo-dp__hint">{{ t('immo.contracts.dep.separate_hint') }}</p>
            </template>
            <template #actions>
                <v-btn v-if="dep && can_write" size="small" variant="tonal" prepend-icon="mdi-pencil-outline" @click="open_agree">{{ t('immo.contracts.dep.edit') }}</v-btn>
            </template>
        </section-card>

        <section-card v-if="dep" :title="t('immo.contracts.dep.installments')" icon="mdi-calendar-multiple-check">
            <v-table density="comfortable">
                <thead><tr><th>#</th><th>{{ t('immo.contracts.dep.due') }}</th><th class="immo-dp__num">{{ t('immo.contracts.dep.amount') }}</th><th>{{ t('immo.contracts.dep.state') }}</th><th /></tr></thead>
                <tbody>
                    <tr v-for="i in dep.installments" :key="i.id">
                        <td>{{ i.installment_no }}</td>
                        <td>{{ formatDate(i.due_on) }}</td>
                        <td class="immo-dp__num">{{ formatMoney(i.amount) }}</td>
                        <td><v-chip size="small" variant="tonal" :color="paid_of(i) >= Number(i.amount) ? 'success' : (i.due_on < today ? 'error' : undefined)">{{ paid_of(i) >= Number(i.amount) ? t('immo.contracts.dep.paid') : (i.due_on < today ? t('immo.contracts.dep.late') : t('immo.contracts.dep.planned')) }}</v-chip></td>
                        <td class="immo-dp__act"><v-btn v-if="can_write && paid_of(i) < Number(i.amount)" size="small" variant="tonal" prepend-icon="mdi-cash-plus" @click="open_book('payment_in', i)">{{ t('immo.contracts.dep.record_payment') }}</v-btn></td>
                    </tr>
                </tbody>
            </v-table>
        </section-card>

        <section-card v-if="dep" :title="t('immo.contracts.dep.moves')" icon="mdi-swap-horizontal">
            <div v-if="!moves.length" class="immo-dp__hint">{{ t('immo.contracts.dep.moves_none') }}</div>
            <v-table v-else density="compact">
                <thead><tr><th>{{ t('immo.contracts.dep.date') }}</th><th>{{ t('immo.contracts.dep.kind') }}</th><th class="immo-dp__num">{{ t('immo.contracts.dep.amount') }}</th><th>{{ t('immo.contracts.dep.note') }}</th><th /></tr></thead>
                <tbody>
                    <tr v-for="m in moves" :key="m.key" :class="{ 'immo-dp__reversed': reversed.has(m.key) }">
                        <td>{{ formatDate(m.values.booked_on) }}</td>
                        <td>{{ m.labels.transaction_kind_code }}</td>
                        <td class="immo-dp__num">{{ formatMoney(m.values.amount) }}</td>
                        <td>{{ m.values.reason || m.values.note || '' }}<v-chip v-if="reversed.has(m.key)" size="x-small" variant="tonal" class="immo-dp__chip">{{ t('immo.contracts.dep.reversed') }}</v-chip></td>
                        <td class="immo-dp__act"><v-btn v-if="can_write && m.values.transaction_kind_code !== 'correction' && !reversed.has(m.key)" size="x-small" variant="text" @click="open_book('correction', null, m)">{{ t('immo.contracts.dep.correct') }}</v-btn></td>
                    </tr>
                </tbody>
            </v-table>
            <div v-if="can_write" class="immo-dp__btns">
                <v-btn v-for="k in book_kinds" :key="k" size="small" variant="tonal" @click="open_book(k)">{{ catLabel('deposit_transaction_kinds_immo', k) }}</v-btn>
            </div>
        </section-card>

        <section-card v-if="dep" :title="t('immo.contracts.dep.final')" icon="mdi-clipboard-check-outline">
            <p class="immo-dp__hint">{{ t('immo.contracts.dep.final_hint') }}</p>
            <v-alert v-if="return_due" type="warning" variant="tonal" density="compact" class="immo-dp__alert">{{ t('immo.contracts.dep.return_due', { date: formatDate(return_due) }) }}</v-alert>
            <dl class="immo-dp__kv">
                <dt>{{ t('immo.contracts.dep.balance') }}</dt><dd>{{ formatMoney(dep.balance) }}</dd>
                <dt>{{ t('immo.contracts.dep.offset') }}</dt><dd>{{ formatMoney(dep.offset) }}</dd>
                <dt>{{ t('immo.contracts.dep.returned') }}</dt><dd>{{ formatMoney(dep.returned) }}</dd>
            </dl>
            <v-btn v-if="can_write && Number(dep.balance) > 0" color="primary" variant="flat" size="small" prepend-icon="mdi-cash-refund" @click="open_book('return_out')">{{ t('immo.contracts.dep.pay_back') }}</v-btn>
        </section-card>

        <v-dialog v-model="agree_open" max-width="640" :fullscreen="display.smAndDown.value" scrollable>
            <v-card>
                <v-card-title class="d-flex align-center">{{ dep ? t('immo.contracts.dep.edit') : t('immo.contracts.dep.agree') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="agree_open = false" /></v-card-title>
                <v-card-text>
                    <v-alert v-if="agree_error" type="error" variant="tonal" density="compact" class="immo-dp__alert">{{ agree_error }}</v-alert>
                    <v-select v-model="agree.deposit_kind_code" :items="kind_items" :label="t('immo.contracts.dep.kind_agreed')" />
                    <v-row density="compact">
                        <v-col cols="12" sm="6"><v-text-field v-model.number="agree.basis_months" type="number" step="0.5" :label="t('immo.contracts.dep.months')" :hint="t('immo.contracts.dep.months_hint')" persistent-hint @update:model-value="from_months" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model.number="agree.amount_agreed" type="number" step="0.01" :label="t('immo.contracts.dep.agreed')" suffix="€" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model.number="agree.installments_count" type="number" min="1" max="3" :label="t('immo.contracts.dep.rate_count')" :hint="t('immo.contracts.dep.rate_hint')" persistent-hint /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="agree.agreed_on" type="date" :label="t('immo.contracts.dep.agreed_on')" /></v-col>
                    </v-row>
                    <v-switch v-model="agree.is_interest_bearing" color="primary" :label="t('immo.contracts.dep.interest_bearing')" />
                    <v-text-field v-if="agree.is_interest_bearing" v-model.number="agree.interest_rate_pct" type="number" step="0.01" :label="t('immo.contracts.dep.rate_pct')" suffix="%" />
                    <contracts-lookup v-model="agree.deposit_account_id" entity="party_bank_accounts_immo" :label="t('immo.contracts.dep.account')" clearable />
                    <v-text-field v-model="agree.account_note" :label="t('immo.contracts.dep.account_note')" :hint="t('immo.contracts.dep.separate_hint')" persistent-hint />
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="agree_open = false">{{ t('immo.cancel') }}</v-btn><v-btn color="primary" variant="flat" :loading="busy" @click="save_agree">{{ t('immo.save') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="book_open" max-width="520" :fullscreen="display.smAndDown.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ catLabel('deposit_transaction_kinds_immo', book.transaction_kind_code) }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="book_open = false" /></v-card-title>
                <v-card-text>
                    <v-alert v-if="book_error" type="error" variant="tonal" density="compact" class="immo-dp__alert">{{ book_error }}</v-alert>
                    <v-text-field v-model="book.booked_on" type="date" :label="t('immo.contracts.dep.date')" />
                    <v-text-field v-if="book.transaction_kind_code !== 'correction'" v-model.number="book.amount" type="number" step="0.01" :label="t('immo.contracts.dep.amount')" suffix="€" :error-messages="book_err.amount" autofocus />
                    <v-text-field v-if="book.transaction_kind_code === 'correction'" v-model="book.reason" :label="t('immo.contracts.dep.reason')" :hint="t('immo.contracts.dep.reason_hint')" persistent-hint :error-messages="book_err.reason" autofocus />
                    <v-text-field v-else v-model="book.note" :label="t('immo.contracts.dep.note')" />
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="book_open = false">{{ t('immo.cancel') }}</v-btn><v-btn color="primary" variant="flat" :loading="busy" @click="save_book">{{ t('immo.save') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import ContractsLookup from './contracts-lookup.vue'
import { todayIso } from './contracts-common.js'

const props = defineProps({ data: { type: Object, required: true }, contract_id: { type: Number, required: true }, readonly: Boolean })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()
const display = useDisplay()
const today = todayIso()

const moves = ref([])
const dep_row = ref(null)
const return_due = ref('')
const agree_open = ref(false)
const agree = reactive({})
const agree_error = ref('')
const book_open = ref(false)
const book = reactive({})
const book_err = reactive({})
const book_error = ref('')
const busy = ref(false)

const dep = computed(() => (props.data.deposits || [])[0] || null)
const can_write = computed(() => !props.readonly && store.can('contract.write'))
const kind_items = computed(() => catItems('deposit_kinds_immo'))
const book_kinds = ['payment_in', 'interest_credit', 'return_out', 'offset_claim']
const reversed = computed(() => new Set(moves.value.filter(m => m.values.reverses_id).map(m => m.values.reverses_id)))
const net_rent = computed(() => (props.data.rent?.items || []).filter(x => x.counts_as_net_cold_rent).reduce((s, x) => s + Number(x.monthly_amount || 0), 0))

function paid_of(i) {
    return moves.value.filter(m => m.values.installment_id === i.id && m.values.transaction_kind_code === 'payment_in' && !reversed.value.has(m.key)).reduce((s, m) => s + Number(m.values.amount), 0)
}
async function load() {
    if (!dep.value) { moves.value = []; dep_row.value = null; return }
    try {
        const [m, d, tm] = await Promise.all([
            store.immoCall('entityList', { entity: 'deposit_transactions_immo', filter: [{ column: 'deposit_id', op: 'eq', value: dep.value.deposit_id }], sort: [{ column: 'booked_on', dir: 'desc' }], limit: 200, columns: ['transaction_kind_code', 'booked_on', 'amount', 'installment_id', 'reverses_id', 'reason', 'note'] }),
            store.immoCall('entityGet', { entity: 'deposits_immo', id: dep.value.deposit_id }),
            store.immoCall('entityList', { entity: 'terminations_immo', filter: [{ column: 'contract_id', op: 'eq', value: props.contract_id }], limit: 5, columns: ['deposit_return_due_on'] }).catch(() => ({ rows: [] })),
        ])
        moves.value = m.rows || []
        dep_row.value = d
        return_due.value = (tm.rows || []).map(r => r.values.deposit_return_due_on).filter(Boolean).sort().pop() || ''
    } catch { moves.value = [] }
}
function from_months(v) {
    if (v && net_rent.value) agree.amount_agreed = Math.round(Number(v) * net_rent.value * 100) / 100
}
function open_agree() {
    agree_error.value = ''
    Object.keys(agree).forEach(k => delete agree[k])
    const v = dep_row.value?.values || {}
    Object.assign(agree, dep.value ? { deposit_kind_code: v.deposit_kind_code, amount_agreed: Number(v.amount_agreed), basis_months: v.basis_months !== null ? Number(v.basis_months) : null, installments_count: v.installments_count || 1, agreed_on: v.agreed_on, is_interest_bearing: !!v.is_interest_bearing, interest_rate_pct: v.interest_rate_pct, deposit_account_id: v.deposit_account_id, account_note: v.account_note }
        : { deposit_kind_code: 'cash', basis_months: 3, installments_count: 3, is_interest_bearing: false, agreed_on: today })
    if (!dep.value) from_months(agree.basis_months)
    agree_open.value = true
}
async function save_agree() {
    busy.value = true
    agree_error.value = ''
    try {
        const d = { ...agree }
        if (dep.value) d.id = dep.value.deposit_id
        for (const k of Object.keys(d)) if (d[k] === '' || d[k] === undefined) d[k] = null
        await store.immoCall('saveLease', { contract_id: props.contract_id, deposit: d })
        agree_open.value = false
        emit('changed')
    } catch (e) { agree_error.value = store.errorText(e) } finally { busy.value = false }
}
function open_book(kind, inst = null, move = null) {
    book_error.value = ''
    Object.keys(book_err).forEach(k => delete book_err[k])
    Object.keys(book).forEach(k => delete book[k])
    Object.assign(book, { transaction_kind_code: kind, booked_on: today, amount: inst ? Number(inst.amount) : (kind === 'return_out' ? Number(dep.value.balance) : null), installment_id: inst?.id ?? null, reverses_id: move?.key ?? null, reason: '', note: '' })
    book_open.value = true
}
async function save_book() {
    busy.value = true
    book_error.value = ''
    Object.keys(book_err).forEach(k => delete book_err[k])
    try {
        const p = { deposit_id: dep.value.deposit_id, transaction_kind_code: book.transaction_kind_code, booked_on: book.booked_on }
        if (book.transaction_kind_code === 'correction') { p.reverses_id = book.reverses_id; p.reason = book.reason } else { p.amount = book.amount; if (book.installment_id) p.installment_id = book.installment_id; if (book.note) p.note = book.note }
        await store.immoCall('bookDepositTransaction', p)
        book_open.value = false
        emit('changed')
    } catch (e) { Object.assign(book_err, store.fieldErrors(e)); book_error.value = store.errorText(e) } finally { busy.value = false }
}

watch(() => props.data, load)
onMounted(load)
</script>

<style scoped>
.immo-dp { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.immo-dp__cards { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.immo-dp__card { flex: 1 1 10rem; display: flex; flex-direction: column; padding: var(--oserp-gap); background: var(--oserp-surface-soft); border-radius: var(--oserp-radius-sm); }
.immo-dp__card strong { font-size: 1.25rem; }
.immo-dp__label, .immo-dp__sub, .immo-dp__hint { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-dp__hint { margin: var(--oserp-gap-sm) 0; }
.immo-dp__alert { margin-bottom: var(--oserp-gap); }
.immo-dp__kv { display: grid; grid-template-columns: minmax(9rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0; }
.immo-dp__kv dd { margin: 0; }
.immo-dp__num { text-align: right; white-space: nowrap; }
.immo-dp__act { text-align: right; white-space: nowrap; }
.immo-dp__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-lg); color: var(--oserp-text-muted); text-align: center; }
.immo-dp__btns { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap); }
.immo-dp__reversed td { text-decoration: line-through; color: var(--oserp-text-muted); }
.immo-dp__chip { margin-left: var(--oserp-gap-sm); text-decoration: none; }
@media (max-width: 600px) { .immo-dp__kv { grid-template-columns: 1fr; } }
</style>
