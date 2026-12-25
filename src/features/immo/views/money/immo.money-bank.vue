<!-- src/features/immo/views/money/immo.money-bank.vue -->
<!--
    Bank-Eingang (Fließband): noch nicht zugeordnete Bankumsätze der Mietkonten mit dem besten Vorschlag je Zeile
    (Vertrag, Monat/Posten, Erkennungsgrund, Sicherheit). Ein Klick bucht – Miete und Nebenkosten-Vorauszahlung getrennt;
    der Abgleich zeigt Soll, Zahlung und Differenz. Alle sicheren auf einmal buchen (mit Vorschau), Teil-, Über- und
    Sammelzahlung, Zahlung durch das Amt, manuelle Zuordnung, Ablehnen mit Lernen und Rückgängig.
    Tasten: Pfeil hoch/runter wählt, Enter bucht, A ordnet von Hand zu, D zeigt Einzelheiten, X lehnt ab.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.money.bank.title')" :subtitle="t('immo.money.bank.subtitle')">
            <template #actions>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-refresh" :loading="loading" @click="load(true)">{{ t('immo.money.bank.refresh') }}</v-btn>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-check-all" :disabled="!safe_count || !store.can('payment.book')" @click="openBatch">
                    {{ t('immo.money.bank.book_safe', { n: safe_count }) }}
                </v-btn>
            </template>
        </page-header>
        <money-tabs :counts="{ bank: items.length }" />

        <money-owner-gate>
            <v-alert v-if="!store.can('payment.read')" type="warning" variant="tonal">{{ t('immo.money.no_right') }}</v-alert>
            <template v-else>
                <money-bank-accounts @synced="afterSync" @changed="load(true)" />

                <!-- Eingänge sind die Mieten; Ausgänge (Rückbuchungen, Erstattungen) stehen getrennt, damit sie die Liste nicht füllen -->
                <v-btn-toggle v-model="direction" mandatory density="comfortable" variant="outlined" color="primary" rounded="lg" class="immo-money-bank__dir" data-immo-bank="direction" :aria-label="t('immo.money.bank.dir_label')">
                    <v-btn value="in" prepend-icon="mdi-arrow-down-bold-circle-outline">{{ t('immo.money.bank.dir_in') }} <b v-if="data" class="immo-money-bank__count">{{ data.total_in ?? '' }}</b></v-btn>
                    <v-btn value="out" prepend-icon="mdi-arrow-up-bold-circle-outline">{{ t('immo.money.bank.dir_out') }} <b v-if="data" class="immo-money-bank__count">{{ data.total_out ?? '' }}</b></v-btn>
                </v-btn-toggle>
                <tx-filter-bar v-model:search="search" v-model:from="from_date" v-model:to="to_date">
                    <v-btn-toggle v-model="filter" mandatory density="compact" variant="outlined" rounded="lg" :aria-label="t('immo.money.bank.filter_label')">
                        <v-btn v-for="f in filters" :key="f.key" :value="f.key" size="small" :color="f.color">
                            {{ t(`immo.money.bank.filter.${f.key}`) }} <b class="immo-money-bank__count">{{ f.count }}</b>
                        </v-btn>
                    </v-btn-toggle>
                </tx-filter-bar>

                <v-progress-linear v-if="loading && !data" indeterminate />
                <v-alert v-else-if="error" type="error" variant="tonal">
                    {{ store.errorText(error) }}
                    <template #append><v-btn size="small" variant="text" @click="load()">{{ t('immo.retry') }}</v-btn></template>
                </v-alert>
                <div v-else-if="!items.length" class="immo-money-bank__empty">
                    <v-icon size="x-large">mdi-bank-check</v-icon>
                    <p class="immo-money-bank__empty-title">{{ period_set ? t('immo.money.bank.no_hits') : t('immo.money.bank.empty') }}</p>
                    <p>{{ period_set ? t('immo.money.bank.no_hits_hint') : t('immo.money.bank.empty_hint') }}</p>
                    <v-btn variant="tonal" size="small" :to="{ name: 'immo-money-accounts' }" prepend-icon="mdi-book-account-outline">{{ t('immo.money.bank.next_accounts') }}</v-btn>
                </div>
                <template v-else>
                    <v-alert v-if="more_count > 0" type="info" variant="tonal" density="compact" class="immo-money-bank__more-hint">
                        {{ t('immo.money.bank.more_open', { n: items.length, total: data.total }) }}
                    </v-alert>
                    <p class="immo-money-bank__keys"><v-icon size="small">mdi-keyboard-outline</v-icon> {{ t('immo.money.bank.keys') }}</p>
                    <p v-if="!shown.length" class="immo-money-bank__none">{{ t('immo.money.bank.no_hits') }}</p>
                    <div
                        ref="list_el"
                        class="immo-money-bank__list"
                        tabindex="0"
                        role="listbox"
                        :aria-label="t('immo.money.bank.list_label')"
                        :aria-activedescendant="shown[sel] ? 'immo-bank-row-' + shown[sel].bank_transaction_id : undefined"
                        @keydown="onKey"
                    >
                        <article
                            v-for="(it, i) in shown"
                            :id="'immo-bank-row-' + it.bank_transaction_id"
                            :key="it.bank_transaction_id"
                            role="option"
                            :aria-selected="i === sel"
                            class="immo-money-bank__row"
                            :class="{ 'immo-money-bank__row--sel': i === sel, 'immo-money-bank__row--safe': rowKind(it) === 'safe' }"
                            @click="sel = i"
                        >
                            <div class="immo-money-bank__tx">
                                <div class="immo-money-bank__amount"><money-amount :value="it.amount" signed /></div>
                                <div class="immo-money-bank__meta">{{ formatDate(it.transdate) }} · {{ it.remote_name || t('immo.money.bank.unknown_payer') }}</div>
                                <div class="immo-money-bank__purpose">{{ it.purpose }}</div>
                            </div>

                            <div class="immo-money-bank__sug">
                                <template v-if="current(it)">
                                    <div class="immo-money-bank__who">
                                        <v-icon size="small" :color="current(it).safe ? 'success' : 'warning'">{{ current(it).safe ? 'mdi-shield-check-outline' : 'mdi-help-circle-outline' }}</v-icon>
                                        <router-link :to="{ name: 'immo-money-account', params: { id: String(current(it).contract_id) } }" class="immo-money-bank__link" @click.stop>{{ who(current(it)) }}</router-link>
                                        <v-chip size="x-small" variant="tonal" :color="confColor(current(it).confidence)">{{ Math.round(Number(current(it).confidence) * 100) }} %</v-chip>
                                    </div>
                                    <div class="immo-money-bank__why">{{ t('immo.money.bank.because') }}: {{ catLabel('match_methods_immo', current(it).method, current(it).method) }}</div>
                                    <div class="immo-money-bank__what">{{ planText(current(it).plan, current(it).flags || []) }}</div>
                                    <div v-if="(current(it).flags || []).length" class="immo-money-bank__flags">
                                        <v-chip v-for="f in current(it).flags" :key="f" size="x-small" variant="tonal" :color="flagColor(f)">{{ flagLabel(f) }}</v-chip>
                                    </div>
                                    <p v-if="!current(it).safe && !(current(it).flags || []).length" class="immo-money-bank__why-not">
                                        <v-icon size="small">mdi-information-outline</v-icon> {{ (it.suggestions || []).length > 1 ? t('immo.money.bank.ambiguous') : t('immo.money.bank.check_needed') }}
                                    </p>
                                    <div class="immo-money-bank__check">
                                        <span>{{ t('immo.money.plan.soll') }}: <money-amount :value="soll(current(it).plan)" /></span>
                                        <span>{{ t('immo.money.plan.ist') }}: <money-amount :value="it.amount" /></span>
                                        <span :class="{ 'immo-money-bank__diff': Math.abs(diff(it)) > 0.004 }">{{ t('immo.money.plan.difference') }}: <money-amount :value="diff(it)" /></span>
                                    </div>
                                    <div v-if="(it.suggestions || []).length > 1" class="immo-money-bank__alts">
                                        <span>{{ t('immo.money.bank.others') }}:</span>
                                        <v-chip v-for="(s, k) in it.suggestions.slice(0, 5)" :key="s.suggestion_id" size="x-small" :variant="alt[it.bank_transaction_id] === k || (alt[it.bank_transaction_id] === undefined && k === 0) ? 'flat' : 'outlined'" :title="who(s)" @click.stop="alt[it.bank_transaction_id] = k">{{ s.place || s.party }} · {{ Math.round(Number(s.confidence) * 100) }} %</v-chip>
                                        <span v-if="it.suggestions.length > 5" class="immo-money-bank__more">{{ t('immo.money.bank.more_others', { n: it.suggestions.length - 5 }) }}</span>
                                    </div>
                                    <v-expand-transition>
                                        <div v-if="open_detail[it.bank_transaction_id]" class="immo-money-bank__detail"><money-plan-table :plan="current(it).plan" /></div>
                                    </v-expand-transition>
                                </template>
                                <p v-else class="immo-money-bank__none">{{ t('immo.money.bank.no_suggestion') }}</p>
                            </div>

                            <div class="immo-money-bank__act">
                                <v-btn v-if="current(it)" color="primary" variant="flat" prepend-icon="mdi-check" :loading="busy_tx === it.bank_transaction_id" :disabled="!!busy_tx || !store.can('payment.book')" @click.stop="book(it)">
                                    {{ current(it).safe ? t('immo.money.book') : t('immo.money.book_anyway') }}
                                </v-btn>
                                <v-btn variant="tonal" size="small" prepend-icon="mdi-pencil-outline" :disabled="!store.can('payment.book')" @click.stop="openAssign(it)">{{ t('immo.money.bank.assign') }}</v-btn>
                                <v-btn variant="tonal" size="small" prepend-icon="mdi-swap-horizontal" :disabled="!store.can('payment.book')" :title="t('immo.money.bank.to_account_hint')" @click.stop="openChart(it)">{{ t('immo.money.bank.to_account') }}</v-btn>
                                <v-btn v-if="current(it)" variant="text" size="small" icon="mdi-text-box-search-outline" :aria-label="t('immo.money.bank.details')" :title="t('immo.money.bank.details')" @click.stop="open_detail[it.bank_transaction_id] = !open_detail[it.bank_transaction_id]" />
                                <v-btn variant="text" size="small" icon="mdi-close-circle-outline" :aria-label="t('immo.money.bank.reject')" :title="t('immo.money.bank.reject')" :disabled="!store.can('payment.book')" @click.stop="openReject(it)" />
                            </div>
                        </article>
                    </div>
                </template>

                <section-card v-if="recent.length" :title="t('immo.money.bank.recent')" icon="mdi-history" class="immo-money-bank__recent">
                    <p class="immo-money-bank__hint">{{ t('immo.money.bank.recent_hint') }}</p>
                    <ul class="immo-money-bank__recent-list">
                        <li v-for="r in recent" :key="r.payment_id">
                            <span><money-amount :value="r.amount" /> · {{ r.party }}</span>
                            <v-btn size="small" variant="text" prepend-icon="mdi-undo" :disabled="!store.can('payment.book')" @click="openUndo(r)">{{ t('immo.money.undo') }}</v-btn>
                        </li>
                    </ul>
                </section-card>
            </template>
        </money-owner-gate>

        <!-- Umsatz ohne Vertrag auf ein Sachkonto buchen (Finanzamt, Umbuchung, Privat, Bankgebühren): Dialog des Banking-Moduls -->
        <chart-booking-dialog v-model="chart_open" :transaction="chart_tx" @done="afterChart" />

        <money-payment-dialog v-model="assign_open" :tx="assign_tx" :initial_contract="assign_contract" :initial_label="assign_label" @booked="afterManual" />

        <v-dialog v-model="batch_open" max-width="720" scrollable :fullscreen="display.smAndDown.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.bank.batch_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="batch_open = false" /></v-card-title>
                <v-card-text>
                    <p>{{ t('immo.money.bank.batch_text', { n: batch?.booked_count || 0 }) }}</p>
                    <v-progress-linear v-if="batch_loading" indeterminate />
                    <v-table v-else-if="batch" density="compact">
                        <thead><tr><th>{{ t('immo.money.date') }}</th><th>{{ t('immo.money.bank.payer') }}</th><th class="text-end">{{ t('immo.money.amount') }}</th><th>{{ t('immo.money.contract') }}</th></tr></thead>
                        <tbody>
                            <tr v-for="b in batch.booked" :key="b.bank_transaction_id">
                                <td>{{ formatDate(byTx(b.bank_transaction_id)?.transdate) }}</td>
                                <td>{{ byTx(b.bank_transaction_id)?.remote_name }}</td>
                                <td class="text-end"><money-amount :value="byTx(b.bank_transaction_id)?.amount" /></td>
                                <td>{{ who(byTx(b.bank_transaction_id)?.best) }}</td>
                            </tr>
                        </tbody>
                    </v-table>
                    <p v-if="batch?.skipped?.length" class="immo-money-bank__hint">{{ t('immo.money.bank.batch_skipped', { n: batch.skipped.length }) }}</p>
                    <p class="immo-money-bank__hint">{{ t('immo.money.bank.batch_law') }}</p>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="batch_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" prepend-icon="mdi-check-all" :loading="batch_busy" :disabled="!batch?.booked_count" @click="bookBatch">{{ t('immo.money.bank.batch_go', { n: batch?.booked_count || 0 }) }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="reject_open" max-width="520">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.bank.reject_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="reject_open = false" /></v-card-title>
                <v-card-text>
                    <p v-if="reject_tx">{{ formatMoney(reject_tx.amount) }} · {{ reject_tx.remote_name }}</p>
                    <v-textarea v-model="reject_reason" rows="2" auto-grow :label="t('immo.money.reason_optional')" />
                    <v-checkbox v-if="reject_sug" v-model="reject_learn" :label="t('immo.money.bank.learn')" hide-details />
                    <p class="immo-money-bank__hint">{{ t('immo.money.bank.reject_hint') }}</p>
                </v-card-text>
                <v-card-actions>
                    <v-btn variant="text" @click="reject_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-spacer />
                    <v-btn v-if="reject_sug" variant="tonal" :loading="busy" @click="rejectSuggestion">{{ t('immo.money.bank.reject_wrong') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" @click="ignoreTx">{{ t('immo.money.bank.reject_not_rental') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="undo_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.undo_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="undo_open = false" /></v-card-title>
                <v-card-text>
                    <v-text-field v-model="undo_reason" :label="t('immo.money.reason')" autofocus @keydown.enter="undo" />
                    <p class="immo-money-bank__hint">{{ t('immo.money.undo_hint') }}</p>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="undo_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" :disabled="!undo_reason.trim()" @click="undo">{{ t('immo.money.undo') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, nextTick, onMounted, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useDisplay } from 'vuetify'
import i18n from '@/i18n/index.js'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import MoneyTabs from '../../components/money/money-tabs.vue'
import MoneyOwnerGate from '../../components/money/money-owner-gate.vue'
import MoneyAmount from '../../components/money/money-amount.vue'
import MoneyBankAccounts from '../../components/money/money-bank-accounts.vue'
import TxFilterBar from '@/features/banking/components/tx-filter-bar.component.vue'
import { matchesTxSearch } from '@/features/banking/composables/useTxSearch.js'
import MoneyPlanTable from '../../components/money/money-plan-table.vue'
import MoneyPaymentDialog from '../../components/money/money-payment-dialog.vue'
import ChartBookingDialog from '@/features/banking/components/chart-booking-dialog.component.vue'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import { catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { kindLabel, periodLabel, round2, useMoneyRun } from '../../composables/useMoney.js'

const { t } = useI18n()
const display = useDisplay()
const { store, busy, run } = useMoneyRun()

const data = ref(null)
const loading = ref(false)
const error = ref(null)
const filter = ref('all')
// Suche und Zeitraum wie in der Umsatzliste des Bankings; der Zeitraum startet auf "Gesamt", weil offene Umsätze jedes Alters zählen
const search = ref('')
const from_date = ref('')
const to_date = ref('')
const sel = ref(0)
const alt = reactive({})
const open_detail = reactive({})
const busy_tx = ref(null)
const recent = ref([])
const list_el = ref(null)

const direction = ref('in')
const items = computed(() => data.value?.items || [])
const current = (it) => (it.suggestions?.[alt[it.bank_transaction_id] ?? 0]) || it.best || null
const rowKind = (it) => { const c = current(it); return !c ? 'unmatched' : c.safe ? 'safe' : 'check' }
const counts = computed(() => ({
    all: items.value.length,
    safe: items.value.filter(i => rowKind(i) === 'safe').length,
    check: items.value.filter(i => rowKind(i) === 'check').length,
    unmatched: items.value.filter(i => rowKind(i) === 'unmatched').length,
}))
const safe_count = computed(() => counts.value.safe)
const FILTER_COLORS = { safe: 'success', check: 'warning' }
const filters = computed(() => ['all', 'safe', 'check', 'unmatched'].map(key => ({ key, count: counts.value[key], color: FILTER_COLORS[key] })))
// Wer zahlt: Kurzname der Wohnung und Mieter (beides aus der Datenbank)
const who = (s) => [s?.place, s?.party].filter(Boolean).join(' · ')
const haystack = (it) => [it.remote_name, it.purpose, who(current(it)), String(it.amount ?? '')].filter(Boolean).join(' ').toLowerCase()
const shown = computed(() => items.value.filter(i => (filter.value === 'all' || rowKind(i) === filter.value) && matchesTxSearch(search.value, haystack(i), i.amount)))
const period_set = computed(() => !!(from_date.value || to_date.value))
const more_count = computed(() => Math.max(0, Number(data.value?.total || 0) - items.value.length))
const byTx = (id) => items.value.find(i => i.bank_transaction_id === id)

const soll = (plan) => round2((plan?.lines || []).filter(l => l.charge_id).reduce((s, l) => s + Number(l.open_before || 0), 0))
function diff(it) {
    const plan = current(it)?.plan
    const credit = (plan?.lines || []).filter(l => !l.charge_id).reduce((s, l) => s + Number(l.amount || 0), 0)
    return round2(credit > 0.004 ? credit : Number(it.amount) - soll(plan))
}
// Nennt der Zweck eine Leistung, für die im Vertrag nichts erfasst ist (Strom, Stellplatz, Kaution, Abrechnung), steht das statt einer Verteilung da
function planText(plan, flags = []) {
    const ls = (plan?.lines || []).filter(l => l.charge_id)
    const missing = flags.find(f => f.startsWith('no_position'))
    if (missing) return t(`immo.money.bank.plan_${missing}`)
    if (!ls.length) return t('immo.money.bank.plan_credit')
    const parts = ls.map(l => `${kindLabel(l.kind)} ${formatMoney(l.amount)}`)
    const months = [...new Set(ls.map(l => periodLabel(l.period_from, l.period_to)))]
    const credit = (plan.lines || []).filter(l => !l.charge_id).reduce((s, l) => s + Number(l.amount || 0), 0)
    return `${parts.join(' + ')}, ${months.join(', ')}${credit > 0.004 ? ' + ' + t('immo.money.kind.tenant_credit') + ' ' + formatMoney(credit) : ''}`
}
const confColor = (c) => (Number(c) >= 0.9 ? 'success' : Number(c) >= 0.7 ? 'warning' : 'error')
const flagColor = (f) => (['overpaid', 'chargeback', 'amount_mismatch'].includes(f) || f.startsWith('no_position') ? 'warning' : 'primary')
const flagLabel = (f) => (i18n.global.te(`immo.money.flag.${f}`) ? t(`immo.money.flag.${f}`) : f)

async function load(refresh = false) {
    if (!store.owner_id) return
    loading.value = true
    error.value = null
    try {
        data.value = await store.immoCall('immo_api_payment_inbox', {
            owner_id: store.owner_id, limit: 200, refresh, direction: direction.value, from: from_date.value || undefined, to: to_date.value || undefined
        })
        for (const k of Object.keys(alt)) delete alt[k]
        if (sel.value >= shown.value.length) sel.value = Math.max(0, shown.value.length - 1)
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}

function removeLocal(id) {
    if (!data.value) return
    data.value = { ...data.value, items: data.value.items.filter(i => i.bank_transaction_id !== id) }
    if (sel.value >= shown.value.length) sel.value = Math.max(0, shown.value.length - 1)
}

async function book(it) {
    const s = current(it)
    if (!s || busy_tx.value) return
    busy_tx.value = it.bank_transaction_id
    try {
        const res = await store.immoCall('immo_api_payment_book', { suggestion_id: s.suggestion_id })
        toast.success(t('immo.money.bank.booked_one', { amount: formatMoney(it.amount), party: who(s) }))
        if (res.payment_id) recent.value = [{ payment_id: res.payment_id, amount: it.amount, party: who(s) }, ...recent.value].slice(0, 8)
        removeLocal(it.bank_transaction_id)
        store.refreshCounters?.()
    } catch (e) {
        store.showError(e)
        if (['IMMO_CONFLICT', 'IMMO_LOCKED'].includes(e.code)) load(true)
    } finally {
        busy_tx.value = null
    }
}

// von Hand zuordnen
const assign_open = ref(false)
const chart_open = ref(false)
const chart_tx = ref(null)
// Der Dialog des Banking-Moduls erwartet den Umsatz mit id
function openChart(it) {
    chart_tx.value = { id: it.bank_transaction_id, amount: it.amount, transdate: it.transdate, remote_name: it.remote_name, purpose: it.purpose }
    chart_open.value = true
}
function afterChart() {
    removeLocal(chart_tx.value?.id)
}
const assign_tx = ref(null)
const assign_contract = ref(null)
const assign_label = ref('')
function openAssign(it) {
    const s = current(it)
    assign_tx.value = it
    assign_contract.value = s?.contract_id ?? null
    assign_label.value = who(s)
    assign_open.value = true
}
function afterManual(res) {
    const id = assign_tx.value?.bank_transaction_id
    const pid = res?.payment_id || res?.payment_ids?.[0]
    if (pid) recent.value = [{ payment_id: pid, amount: assign_tx.value.amount, party: assign_label.value || assign_tx.value.remote_name || '' }, ...recent.value].slice(0, 8)
    removeLocal(id)
}

// alle sicheren
const batch_open = ref(false)
const batch = ref(null)
const batch_loading = ref(false)
const batch_busy = ref(false)
async function openBatch() {
    batch_open.value = true
    batch.value = null
    batch_loading.value = true
    try {
        batch.value = await store.immoCall('immo_api_payment_book_batch', { owner_id: store.owner_id, dry_run: true, limit: 500 })
    } catch (e) {
        store.showError(e)
        batch_open.value = false
    } finally {
        batch_loading.value = false
    }
}
async function bookBatch() {
    batch_busy.value = true
    try {
        const res = await store.immoCall('immo_api_payment_book_batch', { owner_id: store.owner_id, limit: 500 })
        toast.success(t('immo.money.bank.batch_done', { n: res.booked_count || 0 }))
        if (res.errors?.length) toast.warning(t('immo.money.bank.batch_errors', { n: res.errors.length }))
        batch_open.value = false
        await load()
    } catch (e) {
        store.showError(e)
    } finally {
        batch_busy.value = false
    }
}

// ablehnen
const reject_open = ref(false)
const reject_tx = ref(null)
const reject_sug = ref(null)
const reject_reason = ref('')
const reject_learn = ref(true)
function openReject(it) {
    reject_tx.value = it
    reject_sug.value = current(it)
    reject_reason.value = ''
    reject_learn.value = true
    reject_open.value = true
}
async function rejectSuggestion() {
    const res = await run('immo_api_payment_reject', { suggestion_id: reject_sug.value.suggestion_id, reason: reject_reason.value || undefined, learn: reject_learn.value }, t('immo.money.bank.rejected'))
    if (res) { reject_open.value = false; await load() }
}
async function ignoreTx() {
    try {
        busy.value = true
        await store.immoCall('immo_api_payment_ignore', { bank_transaction_id: reject_tx.value.bank_transaction_id, reason: reject_reason.value || undefined })
        toast.success(t('immo.money.bank.ignored'))
        reject_open.value = false
        removeLocal(reject_tx.value.bank_transaction_id)
    } catch (e) {
        if (e.isMissing) toast.info(t('immo.money.bank.ignore_missing'))
        else store.showError(e)
    } finally {
        busy.value = false
    }
}

// rückgängig
const undo_open = ref(false)
const undo_entry = ref(null)
const undo_reason = ref('')
function openUndo(r) { undo_entry.value = r; undo_reason.value = t('immo.money.bank.undo_default'); undo_open.value = true }
async function undo() {
    if (!undo_reason.value.trim()) return
    const res = await run('immo_api_payment_unbook', { payment_id: undo_entry.value.payment_id, reason: undo_reason.value.trim() }, t('immo.money.undone'))
    if (res) {
        recent.value = recent.value.filter(r => r.payment_id !== undo_entry.value.payment_id)
        undo_open.value = false
        await load()
    }
}

// Tastatur
function onKey(e) {
    if (e.target !== list_el.value && !e.target.closest?.('.immo-money-bank__row')) return
    if (e.target.closest?.('button, a, input, textarea')) return
    const it = shown.value[sel.value]
    if (e.key === 'ArrowDown') { e.preventDefault(); sel.value = Math.min(shown.value.length - 1, sel.value + 1) }
    else if (e.key === 'ArrowUp') { e.preventDefault(); sel.value = Math.max(0, sel.value - 1) }
    else if (!it) return
    else if (e.key === 'Enter') { e.preventDefault(); book(it) }
    else if (e.key.toLowerCase() === 'a') { e.preventDefault(); openAssign(it) }
    else if (e.key.toLowerCase() === 'd') { e.preventDefault(); open_detail[it.bank_transaction_id] = !open_detail[it.bank_transaction_id] }
    else if (e.key.toLowerCase() === 'x') { e.preventDefault(); openReject(it) }
}
watch(sel, async () => {
    await nextTick()
    document.querySelector('.immo-money-bank__row--sel')?.scrollIntoView({ block: 'nearest' })
})
watch([filter, search], () => { sel.value = 0 })
watch([from_date, to_date], () => { sel.value = 0; load() })

// Nach einem Bankabruf: reichen die neuen Umsätze weiter zurück als das Soll, die fehlenden Monate nachholen, dann die Vorschläge neu berechnen
async function afterSync() {
    if (store.can('payment.book')) {
        try { await store.immoCall('immo_api_charges_backfill', { owner_id: store.owner_id }) } catch (e) { store.showError(e) }
    }
    await load(true)
}
watch(() => store.owner_id, () => load())
watch(direction, () => { sel.value = 0; load() })
onMounted(() => {
    ;['match_methods_immo', 'charge_kinds_immo', 'payer_roles_immo', 'remainder_handlings_immo'].forEach(ensureCatalog)
    load()
})
</script>

<style scoped>
.immo-money-bank__more-hint { margin-bottom: var(--oserp-gap); }
.immo-money-bank__count { margin-left: var(--oserp-gap-xs); }
.immo-money-bank__keys { margin: 0 0 var(--oserp-gap); font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-bank__dir { margin-bottom: var(--oserp-gap); }
.immo-money-bank__list { display: flex; flex-direction: column; gap: var(--oserp-gap); outline: none; border-radius: var(--oserp-radius); }
.immo-money-bank__list:focus-visible { box-shadow: 0 0 0 2px var(--oserp-primary); }
.immo-money-bank__row { display: grid; grid-template-columns: minmax(180px, 1fr) minmax(260px, 2fr) auto; gap: var(--oserp-gap-lg); padding: var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); cursor: pointer; }
.immo-money-bank__row--safe { border-left: 4px solid rgb(var(--v-theme-success)); }
.immo-money-bank__row--sel { background: var(--oserp-primary-faint); border-color: var(--oserp-primary); }
.immo-money-bank__amount { font-size: 1.25rem; font-weight: 600; }
.immo-money-bank__meta { font-size: 0.875rem; }
.immo-money-bank__purpose { margin-top: var(--oserp-gap-xs); font-size: 0.8125rem; color: var(--oserp-text-muted); word-break: break-word; }
.immo-money-bank__who { display: flex; align-items: center; flex-wrap: wrap; gap: var(--oserp-gap-sm); font-weight: 600; }
.immo-money-bank__link { color: inherit; text-decoration: underline; text-decoration-color: var(--oserp-border); }
.immo-money-bank__why, .immo-money-bank__what { margin-top: var(--oserp-gap-xs); font-size: 0.875rem; }
.immo-money-bank__why { color: var(--oserp-text-muted); }
.immo-money-bank__flags, .immo-money-bank__alts { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); margin-top: var(--oserp-gap-sm); font-size: 0.8125rem; }
.immo-money-bank__check { display: flex; flex-wrap: wrap; gap: var(--oserp-gap) var(--oserp-gap-lg); margin-top: var(--oserp-gap-sm); font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-bank__diff { color: rgb(var(--v-theme-warning)); }
.immo-money-bank__detail { margin-top: var(--oserp-gap); }
.immo-money-bank__none { margin: 0; color: var(--oserp-text-muted); }
.immo-money-bank__act { display: flex; flex-direction: column; align-items: stretch; gap: var(--oserp-gap-sm); }
.immo-money-bank__act > .v-btn--icon { align-self: flex-end; }
.immo-money-bank__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); text-align: center; color: var(--oserp-text-muted); }
.immo-money-bank__empty-title { margin: 0; font-size: 1.125rem; font-weight: 600; color: inherit; }
.immo-money-bank__recent { margin-top: var(--oserp-gap-xl); }
.immo-money-bank__recent-list { margin: 0; padding: 0; list-style: none; }
.immo-money-bank__recent-list li { display: flex; align-items: center; justify-content: space-between; gap: var(--oserp-gap); }
.immo-money-bank__hint { margin: var(--oserp-gap) 0 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
@media (max-width: 800px) {
    .immo-money-bank__row { grid-template-columns: 1fr; gap: var(--oserp-gap); }
    .immo-money-bank__act { flex-direction: row; flex-wrap: wrap; }
}
.immo-money-bank__why-not { display: flex; align-items: center; gap: var(--oserp-gap-xs); margin: var(--oserp-gap-xs) 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-bank__more { font-size: 0.75rem; color: var(--oserp-text-muted); }
</style>
