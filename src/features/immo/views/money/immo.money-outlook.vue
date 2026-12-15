<!-- src/features/immo/views/money/immo.money-outlook.vue -->
<!--
    Vorschau und Kontrolle: Liquiditätsvorschau (offene und künftige Sollstellungen, erwartete Einzelposten), Kautionskonto-Prüfer
    (§ 551 BGB: höchstens drei Monatsmieten, Ratenzahlung, getrennte Anlage), Rücklagen mit Zuführung und Entnahme, Forderungen mit
    bald endender Verjährung (§§ 195, 199 BGB).
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.money.outlook.title')" :subtitle="t('immo.money.outlook.subtitle')">
            <template #actions>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-refresh" :loading="loading" @click="load">{{ t('immo.refresh') }}</v-btn>
            </template>
        </page-header>
        <money-tabs />

        <money-owner-gate>
            <v-alert v-if="!store.can('ledger.view_profit')" type="warning" variant="tonal">{{ t('immo.money.profit.no_right') }}</v-alert>
            <template v-else>
                <v-progress-linear v-if="loading && !liquidity" indeterminate />
                <v-alert v-else-if="error" type="error" variant="tonal">
                    {{ store.errorText(error) }}
                    <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
                </v-alert>
                <template v-else>
                    <section-card :title="t('immo.money.outlook.liquidity')" icon="mdi-chart-timeline-variant">
                        <v-row density="compact" class="mb-2">
                            <v-col cols="6" sm="3"><v-select v-model="months" :items="[6, 12, 24]" :label="t('immo.money.outlook.months')" hide-details /></v-col>
                            <v-col cols="6" sm="3"><v-text-field v-model="opening" type="number" step="0.01" :label="t('immo.money.outlook.opening')" :hint="t('immo.money.outlook.opening_hint')" persistent-hint /></v-col>
                        </v-row>
                        <v-alert v-if="liquidity?.shortfall" type="warning" variant="tonal" density="compact" class="mb-3" icon="mdi-cash-remove">
                            {{ t('immo.money.outlook.shortfall', { month: monthName(liquidity.lowest_month), amount: formatMoney(liquidity.lowest) }) }}
                        </v-alert>
                        <v-alert v-else type="success" variant="tonal" density="compact" class="mb-3">{{ t('immo.money.outlook.no_shortfall', { amount: formatMoney(liquidity?.lowest) }) }}</v-alert>
                        <money-trend-chart :months="(liquidity?.months || []).map(m => ({ month: m.month, profit: m.net }))" />
                        <div class="immo-money-ol__scroll">
                            <v-table density="compact">
                                <thead><tr><th>{{ t('immo.money.outlook.month') }}</th><th class="text-end">{{ t('immo.money.outlook.inflow') }}</th><th class="text-end">{{ t('immo.money.outlook.outflow') }}</th><th class="text-end">{{ t('immo.money.outlook.net') }}</th><th class="text-end">{{ t('immo.money.outlook.cumulative') }}</th></tr></thead>
                                <tbody>
                                    <tr v-for="m in liquidity?.months || []" :key="m.month">
                                        <td>{{ monthName(m.month) }}</td>
                                        <td class="text-end"><money-amount :value="m.inflow" /></td>
                                        <td class="text-end"><money-amount :value="m.outflow" /></td>
                                        <td class="text-end"><money-amount :value="m.net" signed /></td>
                                        <td class="text-end"><money-amount :value="m.cumulative" signed /></td>
                                    </tr>
                                </tbody>
                            </v-table>
                        </div>
                        <p class="immo-money-ol__hint">{{ t('immo.money.outlook.liquidity_hint') }}</p>
                    </section-card>

                    <section-card :title="t('immo.money.outlook.deposit')" icon="mdi-safe-square-outline" class="mt-4">
                        <v-alert type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.money.outlook.deposit_law') }}</v-alert>
                        <div v-if="!(deposit?.deposits || []).length" class="immo-money-ol__none">{{ t('immo.money.outlook.deposit_none') }}</div>
                        <template v-else>
                            <div class="immo-money-ol__scroll">
                                <v-table density="compact">
                                    <thead><tr><th>{{ t('immo.money.contract') }}</th><th class="text-end">{{ t('immo.money.outlook.agreed') }}</th><th class="text-end">{{ t('immo.money.outlook.held') }}</th><th>{{ t('immo.money.status') }}</th><th>{{ t('immo.money.outlook.findings') }}</th><th /></tr></thead>
                                    <tbody>
                                        <tr v-for="d in deposit.deposits" :key="d.deposit_id">
                                            <td><router-link :to="{ name: 'immo-money-account', params: { id: String(d.contract_id) } }">{{ d.contract_no }}</router-link></td>
                                            <td class="text-end"><money-amount :value="d.agreed" /></td>
                                            <td class="text-end"><money-amount :value="d.held" /></td>
                                            <td>{{ catLabel('deposit_statuses_immo', d.status, d.status) }}</td>
                                            <td>
                                                <v-chip v-for="(f, i) in d.findings" :key="i" size="x-small" color="warning" variant="tonal" class="mr-1">{{ findingText(f) }}</v-chip>
                                                <span v-if="!d.findings.length" class="immo-money-ol__ok"><v-icon size="small" color="success">mdi-check-circle-outline</v-icon></span>
                                            </td>
                                            <td class="text-end"><v-btn size="x-small" variant="tonal" prepend-icon="mdi-plus" :disabled="!store.can('contract.write')" @click="openDeposit(d)">{{ t('immo.money.outlook.book_deposit') }}</v-btn></td>
                                        </tr>
                                    </tbody>
                                </v-table>
                            </div>
                            <p class="immo-money-ol__sum">
                                {{ t('immo.money.outlook.held_total') }}: <money-amount :value="deposit.held_total" /> ·
                                {{ t('immo.money.outlook.ledger') }} ({{ deposit.ledger_chart_accno }}): <money-amount :value="deposit.ledger_balance" /> ·
                                <span :class="{ 'immo-money-ol__warn': Math.abs(Number(deposit.difference)) > 0.004 }">{{ t('immo.money.plan.difference') }}: <money-amount :value="deposit.difference" /></span>
                            </p>
                            <p class="immo-money-ol__hint">{{ deposit.ledger_note }}</p>
                        </template>
                    </section-card>

                    <section-card :title="t('immo.money.outlook.reserves')" icon="mdi-piggy-bank-outline" class="mt-4">
                        <template #actions>
                            <v-btn size="small" variant="text" prepend-icon="mdi-plus" :to="{ name: 'immo-entities', params: { entity: 'reserve_accounts_immo' }, query: { new: '1' } }">{{ t('immo.money.outlook.reserve_new') }}</v-btn>
                        </template>
                        <div v-if="!(reserves?.accounts || []).length" class="immo-money-ol__none">{{ t('immo.money.outlook.reserves_none') }}</div>
                        <div v-else class="immo-money-ol__scroll">
                            <v-table density="compact">
                                <thead><tr><th>{{ t('immo.money.outlook.reserve') }}</th><th class="text-end">{{ t('immo.money.outlook.balance') }}</th><th class="text-end">{{ t('immo.money.outlook.target') }}</th><th class="text-end">{{ t('immo.money.outlook.gap') }}</th><th /></tr></thead>
                                <tbody>
                                    <tr v-for="r in reserves.accounts" :key="r.reserve_account_id">
                                        <td>{{ r.name }}</td>
                                        <td class="text-end"><money-amount :value="r.balance" /></td>
                                        <td class="text-end"><money-amount :value="r.target" /></td>
                                        <td class="text-end"><money-amount :value="r.gap" /></td>
                                        <td class="text-end"><v-btn size="x-small" variant="tonal" prepend-icon="mdi-swap-vertical" :disabled="!store.can('owner_statement.write')" @click="openReserve(r)">{{ t('immo.money.outlook.move') }}</v-btn></td>
                                    </tr>
                                </tbody>
                            </v-table>
                        </div>
                        <p class="immo-money-ol__hint">{{ t('immo.money.outlook.reserves_hint') }}</p>
                    </section-card>

                    <section-card :title="t('immo.money.outlook.limitation')" icon="mdi-timer-sand" class="mt-4">
                        <div v-if="!(claims?.claims || []).length" class="immo-money-ol__none">{{ t('immo.money.outlook.limitation_none', { n: claims?.within_days || 90 }) }}</div>
                        <v-table v-else density="compact">
                            <thead><tr><th>{{ t('immo.money.contract') }}</th><th>{{ t('immo.money.outlook.claim_type') }}</th><th class="text-end">{{ t('immo.money.account.open') }}</th><th class="text-end">{{ t('immo.money.outlook.ends') }}</th></tr></thead>
                            <tbody>
                                <tr v-for="c in claims.claims" :key="c.claim_id">
                                    <td><router-link v-if="c.contract_id" :to="{ name: 'immo-money-account', params: { id: String(c.contract_id) } }">#{{ c.contract_id }}</router-link></td>
                                    <td>{{ catLabel('claim_types_immo', c.claim_type_code, c.claim_type_code) }}</td>
                                    <td class="text-end"><money-amount :value="c.open" /></td>
                                    <td class="text-end"><v-chip size="x-small" :color="c.expired ? 'error' : 'warning'" variant="tonal">{{ formatDate(c.limitation_ends_on) }} · {{ c.expired ? t('immo.money.outlook.expired') : t('immo.money.days_left', { n: c.days_left }) }}</v-chip></td>
                                </tr>
                            </tbody>
                        </v-table>
                        <p class="immo-money-ol__hint">{{ t('immo.money.outlook.limitation_law') }}</p>
                    </section-card>
                </template>
            </template>
        </money-owner-gate>

        <v-dialog v-model="res_open" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.outlook.move') }}: {{ res_sel?.name }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="res_open = false" /></v-card-title>
                <v-card-text>
                    <v-select v-model="res_form.kind_code" :items="res_kinds" :label="t('immo.money.outlook.move_kind')" />
                    <v-text-field v-model="res_form.amount" type="number" min="0" step="0.01" :label="t('immo.money.amount')" />
                    <v-text-field v-model="res_form.on" type="date" :label="t('immo.money.date')" />
                    <v-text-field v-model="res_form.note" :label="t('immo.money.manual.note')" />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="res_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" :disabled="!(parseAmount(res_form.amount) > 0)" @click="moveReserve">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="dep_open" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.outlook.book_deposit') }}: {{ dep_sel?.contract_no }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="dep_open = false" /></v-card-title>
                <v-card-text>
                    <v-select v-model="dep_form.transaction_kind_code" :items="dep_kinds" :label="t('immo.money.outlook.move_kind')" />
                    <v-text-field v-model="dep_form.amount" type="number" min="0" step="0.01" :label="t('immo.money.amount')" />
                    <v-text-field v-model="dep_form.booked_on" type="date" :label="t('immo.money.date')" />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="dep_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" :disabled="!(parseAmount(dep_form.amount) > 0)" @click="bookDeposit">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import i18n from '@/i18n/index.js'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import MoneyTabs from '../../components/money/money-tabs.vue'
import MoneyOwnerGate from '../../components/money/money-owner-gate.vue'
import MoneyAmount from '../../components/money/money-amount.vue'
import MoneyTrendChart from '../../components/money/money-trend-chart.vue'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import { catItems, catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { parseAmount, todayIso, useMoneyRun } from '../../composables/useMoney.js'

const { t } = useI18n()
const { store, busy, run } = useMoneyRun()
const liquidity = ref(null)
const deposit = ref(null)
const reserves = ref(null)
const claims = ref(null)
const loading = ref(false)
const error = ref(null)
const months = ref(12)
const opening = ref('')

const res_kinds = computed(() => catItems('reserve_movement_kinds_immo'))
const dep_kinds = computed(() => catItems('deposit_transaction_kinds_immo'))
const monthName = (iso) => (iso ? new Intl.DateTimeFormat(i18n.global.locale.value || i18n.global.locale, { month: 'long', year: 'numeric' }).format(new Date(iso + 'T00:00:00')) : '')
function findingText(f) {
    const key = `immo.money.deposit_finding.${f.code}`
    const params = { agreed: formatMoney(f.agreed), max: formatMoney(f.max), held: formatMoney(f.held), missing: formatMoney(f.missing) }
    return i18n.global.te(key) ? t(key, params) : f.code
}

async function load() {
    if (!store.owner_id) return
    loading.value = true
    error.value = null
    try {
        const o = store.owner_id
        const [l, d, r, c] = await store.immoBatch([
            { fn: 'immo_api_liquidity', payload: { owner_id: o, months: Number(months.value), opening: parseAmount(opening.value) ?? undefined } },
            { fn: 'immo_api_deposit_check', payload: { owner_id: o } },
            { fn: 'immo_api_reserves', payload: { owner_id: o } },
            { fn: 'immo_api_receivables_due', payload: { owner_id: o, within_days: 90 } },
        ])
        liquidity.value = l
        deposit.value = d
        reserves.value = r
        claims.value = c
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}

const res_open = ref(false)
const res_sel = ref(null)
const res_form = reactive({ kind_code: 'transfer_in', amount: '', on: '', note: '' })
function openReserve(r) { res_sel.value = r; Object.assign(res_form, { kind_code: 'transfer_in', amount: '', on: todayIso(), note: '' }); res_open.value = true }
async function moveReserve() {
    const res = await run('immo_api_reserves', { reserve_account_id: res_sel.value.reserve_account_id, kind_code: res_form.kind_code, amount: parseAmount(res_form.amount), on: res_form.on, note: res_form.note || undefined }, t('immo.money.saved'))
    if (res) { res_open.value = false; await load() }
}
const dep_open = ref(false)
const dep_sel = ref(null)
const dep_form = reactive({ transaction_kind_code: 'payment_in', amount: '', booked_on: '' })
function openDeposit(d) { dep_sel.value = d; Object.assign(dep_form, { transaction_kind_code: 'payment_in', amount: '', booked_on: todayIso() }); dep_open.value = true }
async function bookDeposit() {
    const res = await run('immo_api_book_deposit_transaction', { deposit_id: dep_sel.value.deposit_id, transaction_kind_code: dep_form.transaction_kind_code, amount: parseAmount(dep_form.amount), booked_on: dep_form.booked_on }, t('immo.money.saved'))
    if (res) { dep_open.value = false; await load() }
}

watch([() => store.owner_id, months], load)
watch(opening, () => { clearTimeout(timer); timer = setTimeout(load, 500) })
let timer = null
onMounted(() => { ['deposit_statuses_immo', 'deposit_transaction_kinds_immo', 'reserve_movement_kinds_immo', 'claim_types_immo'].forEach(ensureCatalog); load() })
</script>

<style scoped>
.immo-money-ol__scroll { overflow-x: auto; }
.immo-money-ol__hint { margin: var(--oserp-gap) 0 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-ol__none { color: var(--oserp-text-muted); }
.immo-money-ol__sum { margin: var(--oserp-gap) 0 0; }
.immo-money-ol__warn { color: rgb(var(--v-theme-warning)); }
</style>
