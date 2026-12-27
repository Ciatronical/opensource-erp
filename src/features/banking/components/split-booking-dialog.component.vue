<template>
    <v-dialog v-model="show" max-width="860" scrollable persistent @after-leave="reset">
        <v-card v-if="transaction" rounded="lg">
            <v-card-title class="d-flex align-center py-3">
                <v-icon start>mdi-call-split</v-icon>
                {{ t('BankingView.splitBooking.title') }}
                <v-spacer />
                <v-btn icon="mdi-close" variant="text" density="compact" @click="show = false" />
            </v-card-title>
            <v-card-subtitle class="pb-2">
                <span :class="isOutgoing ? 'text-error' : 'text-success'" class="font-weight-semibold">{{ formatCurrency(transaction.amount) }}</span>
                · {{ transaction.remote_name || '—' }} · {{ formatDate(transaction.transdate) }}
                <div v-if="transaction.purpose" class="text-caption text-medium-emphasis purpose">{{ transaction.purpose }}</div>
            </v-card-subtitle>

            <v-card-text>
                <v-progress-linear v-if="loading" indeterminate class="mb-4" />
                <template v-else>
                    <p class="text-body-2 text-medium-emphasis mb-3">{{ t('BankingView.splitBooking.hint') }}</p>
                    <v-alert v-if="restored" type="info" variant="tonal" density="compact" class="mb-3">
                        {{ t('BankingView.splitBooking.restored') }}
                    </v-alert>

                    <section-card
                        v-for="(e, i) in entries"
                        :key="e.key"
                        :icon="entryIcon(e)"
                        :title="`${i + 1}. ${entryTitle(e)}`"
                        class="split-entry"
                    >
                        <template #actions>
                            <v-btn
                                icon="mdi-close" size="x-small" variant="text"
                                :title="t('BankingView.splitBooking.remove')"
                                @click="removeEntry(i)"
                            />
                        </template>

                        <!-- Vorhandener offener Beleg: steht fest, nichts einzugeben -->
                        <div v-if="e.type === 'document'" class="d-flex align-center ga-2">
                            <span class="font-weight-bold">{{ e.doc.invnumber }}</span>
                            <span class="text-medium-emphasis text-truncate flex-grow-1 doc-contact">{{ e.doc.contact_name }}</span>
                            <span class="font-weight-medium">{{ formatCurrency(e.doc.open_amount) }}</span>
                        </div>

                        <template v-else>
                            <div class="entry-row">
                                <v-btn-toggle
                                    v-model="e.refund" mandatory divided
                                    density="compact" variant="outlined" color="primary"
                                    class="entry-row__kind"
                                    @update:model-value="checkTax(e)"
                                >
                                    <v-btn :value="false" size="small">{{ t(e.type === 'new_ap' ? 'BankingView.splitBooking.invoice' : 'BankingView.splitBooking.expense') }}</v-btn>
                                    <v-btn :value="true" size="small">{{ t(e.type === 'new_ap' ? 'BankingView.booking.creditNote' : 'BankingView.splitBooking.income') }}</v-btn>
                                </v-btn-toggle>
                                <v-text-field
                                    v-model.number="e.amount"
                                    type="number" step="0.01" min="0"
                                    :label="t('BankingView.splitBooking.amount')"
                                    prepend-inner-icon="mdi-currency-eur"
                                    hide-details
                                    class="entry-row__amount"
                                    @focus="ev => ev.target.select()"
                                >
                                    <template v-if="rest !== 0" #append-inner>
                                        <v-icon
                                            icon="mdi-auto-fix" size="small" color="primary" style="cursor: pointer"
                                            :title="t('BankingView.splitBooking.takeRest')"
                                            @click="takeRest(e)"
                                        />
                                    </template>
                                </v-text-field>
                                <template v-if="e.type === 'new_ap'">
                                    <v-autocomplete
                                        v-model="e.vendor"
                                        :items="vendorItems(e)"
                                        :item-title="vendorTitle"
                                        item-value="id"
                                        return-object no-filter clearable hide-details
                                        :label="t('BankingView.reconciliation.vendor') + ' *'"
                                        :loading="e.searching"
                                        :no-data-text="t('BankingView.splitBooking.vendorHint')"
                                        class="entry-row__vendor"
                                        @update:search="q => onVendorSearch(e, q)"
                                        @update:model-value="v => onVendorPicked(e, v)"
                                    />
                                    <v-text-field
                                        v-model="e.invnumber"
                                        :label="t('BankingView.reconciliation.invnumber')"
                                        hide-details
                                        class="entry-row__number"
                                    />
                                </template>
                            </div>

                            <split-lines
                                v-model="e.lines"
                                :total="Number(e.amount) || 0"
                                :search-accounts="findAccounts"
                                :account-title="a => a ? `${a.accno} ${a.description}` : ''"
                                :account-label="t(e.type === 'new_ap' ? 'BankingView.reconciliation.expenseAccount' : 'BankingView.chartBooking.account') + ' *'"
                                :tax-items="e.type === 'new_ap' ? RATES : accountTaxes(e)"
                                :default-tax="a => defaultTax(e, a)"
                            />

                            <v-file-input
                                v-if="e.type === 'new_ap'"
                                v-model="e.files"
                                :label="t('BankingView.splitBooking.document')"
                                multiple chips show-size clearable hide-details
                                accept=".pdf,.jpg,.jpeg,.png,.webp,.tif,.tiff"
                                prepend-icon="" prepend-inner-icon="mdi-paperclip"
                            />
                        </template>
                    </section-card>

                    <!-- Nächste Position -->
                    <div class="d-flex ga-2 flex-wrap mb-3">
                        <v-btn color="primary" variant="tonal" size="small" prepend-icon="mdi-file-document-plus" @click="addInvoice()">
                            {{ t('BankingView.splitBooking.addInvoice') }}
                        </v-btn>
                        <v-btn color="primary" variant="tonal" size="small" prepend-icon="mdi-file-search-outline" @click="searching = !searching">
                            {{ t('BankingView.splitBooking.addDocument') }}
                        </v-btn>
                        <v-btn color="primary" variant="tonal" size="small" prepend-icon="mdi-percent-outline" @click="addAccount()">
                            {{ t('BankingView.splitBooking.addAccount') }}
                        </v-btn>
                    </div>

                    <!-- Vorhandenen Beleg suchen -->
                    <section-card v-if="searching" icon="mdi-magnify" :title="t('BankingView.booking.manualSearch')" class="split-entry">
                        <template #actions>
                            <v-btn-toggle v-model="searchType" density="compact" variant="outlined" divided mandatory>
                                <v-btn value="ap" size="x-small">{{ t('BankingView.booking.searchTypeAp') }}</v-btn>
                                <v-btn value="ar" size="x-small">{{ t('BankingView.booking.searchTypeAr') }}</v-btn>
                            </v-btn-toggle>
                        </template>
                        <v-text-field
                            v-model="searchText"
                            autofocus clearable hide-details
                            prepend-inner-icon="mdi-magnify"
                            :loading="matching.loading.value"
                            :placeholder="t(searchType === 'ap' ? 'BankingView.booking.searchPlaceholderAp' : 'BankingView.booking.searchPlaceholder')"
                        />
                        <v-list v-if="searchHits.length" density="compact" class="search-hits">
                            <v-list-item v-for="d in searchHits" :key="docKey(d)" @click="addDocument(d)">
                                <v-list-item-title class="d-flex align-center ga-2">
                                    <span class="font-weight-medium">{{ d.invnumber }}</span>
                                    <v-chip v-if="d.is_credit_note" size="x-small" color="info" variant="flat">{{ t('BankingView.booking.creditNote') }}</v-chip>
                                    <span class="text-medium-emphasis text-truncate flex-grow-1 doc-contact">{{ d.contact_name }} · {{ formatDate(d.transdate) }}</span>
                                    <span class="font-weight-medium">{{ formatCurrency(d.open_amount) }}</span>
                                </v-list-item-title>
                            </v-list-item>
                        </v-list>
                        <div v-else-if="searchDone" class="text-caption text-medium-emphasis mt-2">{{ t('BankingView.booking.noSearchResults') }}</div>
                    </section-card>

                    <!-- Die Abrechnung selbst (Kreditkarte, Sammellastschrift) gehört an den Umsatz -->
                    <TransactionDocuments :transaction-id="transaction.id" @changed="onDocuments" />
                </template>
            </v-card-text>

            <v-divider />
            <v-card-actions class="pa-3 flex-wrap">
                <div>
                    <div class="font-weight-medium" :class="rest === 0 ? 'text-success' : 'text-error'">
                        <v-icon size="small" class="mr-1">{{ rest === 0 ? 'mdi-check' : 'mdi-scale-unbalanced' }}</v-icon>
                        {{ restText }}
                    </div>
                    <div v-if="rest === 0 && problem" class="text-caption text-medium-emphasis">{{ problem }}</div>
                </div>
                <v-spacer />
                <v-btn variant="text" @click="show = false">{{ t('BankingView.booking.cancel') }}</v-btn>
                <v-btn color="primary" variant="elevated" prepend-icon="mdi-check" :loading="saving" :disabled="!!problem" @click="book">
                    {{ t('BankingView.splitBooking.book') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
/**
 * Einen Bankumsatz auf mehrere Rechnungen aufteilen.
 *
 * Für Kreditkartenabrechnungen (eine Abbuchung, viele Händler), Sammel-
 * lastschriften (Rechnungen abzüglich Gutschriften) und Auszahlungen von
 * Kartendienstleistern (Kundenrechnungen abzüglich Gebühr). Jede Position ist
 * eine Karte: neue Eingangsrechnung, vorhandener offener Beleg oder ein Betrag
 * ohne Rechnung auf ein Konto. Gebucht wird alles zusammen, sobald die Summe
 * dem Umsatz entspricht (bookTransactionSplit).
 *
 * Wurde eine frühere Aufteilung rückgängig gemacht, stehen deren Rechnungen
 * noch offen da — sie werden beim Öffnen übernommen statt doppelt angelegt.
 *
 * docs: schon ausgewählte Belege aus dem Buchungsdialog.
 */
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useMatching } from '../composables/useMatching.js'
import { useAccounting } from '@/features/accounting/composables/useAccounting.js'
import { newLine, linesError, round2 } from '../composables/useSplitLines.js'
import { useBankDocuments } from '../composables/useBankDocuments.js'
import SectionCard from '@/core/components/layout/section-card.vue'
import SplitLines from './split-lines.component.vue'
import TransactionDocuments from './transaction-documents.component.vue'
import * as alerts from '@/core/utils/alerts.js'

const props = defineProps({
    modelValue:  { type: Boolean, default: false },
    transaction: { type: Object,  default: null },
    docs:        { type: Array,   default: () => [] },
})
const emit = defineEmits(['update:modelValue', 'done', 'documents'])

const { t } = useI18n()
const matching = useMatching()
const { searchAccounts, searchVendors } = useAccounting()
const { fileToBase64 } = useBankDocuments()

const show = computed({ get: () => props.modelValue, set: v => emit('update:modelValue', v) })

const loading  = ref(false)
const saving   = ref(false)
const restored = ref(false)
const entries  = ref([])
const taxes    = ref([])
const feeAccount   = ref(null)   // Gebührenkonto aus den Buchungsvorlagen
const knownVendor  = ref(null)   // zum Umsatz erkannter Lieferant
const hasDocuments = ref(false)
let   nextKey = 1

const amount     = computed(() => round2(props.transaction?.amount))
const isOutgoing = computed(() => amount.value < 0)

// Steuersätze der neuen Rechnungen (wie „Als Eingangsrechnung buchen")
const RATES = [
    { title: '19 %', value: 19, rate: 0.19 },
    { title: '7 %',  value: 7,  rate: 0.07 },
    { title: t('BankingView.split.taxNone'), value: 0, rate: 0 },
]

// ── Summe ────────────────────────────────────────────────────────────────────
// Jede Position erklärt eine Bankbewegung: Geldeingang positiv, Geldausgang
// negativ. Gutschrift und Einnahme drehen das Vorzeichen um.
function effect(e) {
    if (e.type === 'document') return (e.doc.target_type === 'ar' ? 1 : -1) * e.doc.open_amount
    return (e.refund ? 1 : -1) * Math.abs(Number(e.amount) || 0)
}
const rest = computed(() => round2(amount.value - entries.value.reduce((s, e) => s + effect(e), 0)))
const restText = computed(() => {
    if (rest.value === 0) return t('BankingView.splitBooking.restNone', { total: formatCurrency(Math.abs(amount.value)) })
    // Aus Nutzersicht: positiv = es fehlt noch etwas, negativ = zu viel verteilt
    const open = isOutgoing.value ? -rest.value : rest.value
    return open > 0
        ? t('BankingView.booking.selectionRemaining', { amount: formatCurrency(open) })
        : t('BankingView.booking.selectionExceeds', { amount: formatCurrency(-open) })
})

// Erstes Hindernis vor dem Buchen, null = buchbar
const problem = computed(() => {
    if (!entries.value.length || rest.value !== 0) return restText.value
    for (const [i, e] of entries.value.entries()) {
        if (e.type === 'document') continue
        let msg = ''
        if (!(Number(e.amount) > 0)) msg = t('BankingView.split.errorAmount')
        else if (e.type === 'new_ap' && !e.vendor) msg = t('BankingView.splitBooking.errorVendor')
        else {
            const key = linesError(Number(e.amount), e.lines)
            if (key) msg = t('BankingView.split.' + key)
        }
        if (msg) return `${i + 1}. ${msg}`
    }
    return null
})

// ── Positionen ───────────────────────────────────────────────────────────────
function addInvoice(vendor = null, sum = '') {
    const e = { key: nextKey++, type: 'new_ap', refund: !isOutgoing.value, amount: sum, vendor: null, invnumber: '', lines: [newLine(null, 19)], files: [], vendors: [], searching: false }
    entries.value.push(e)
    if (vendor) {
        const added = entries.value[entries.value.length - 1]
        added.vendor = vendor
        onVendorPicked(added, vendor)
    }
}

function addAccount() {
    const acc = feeAccount.value
    entries.value.push({ key: nextKey++, type: 'account', refund: rest.value > 0, amount: rest.value ? Math.abs(rest.value) : '', lines: [newLine(acc, acc ? Number(acc.tax_id) || 0 : 0)] })
}

function addDocument(d) {
    if (entries.value.some(e => e.type === 'document' && docKey(e.doc) === docKey(d))) return
    const doc = {
        target_type:    d.target_type || d.type,
        target_id:      d.target_id ?? d.id,
        invnumber:      d.invnumber,
        contact_name:   d.contact_name,
        open_amount:    Number(d.open_amount) || 0,
        is_credit_note: !!d.is_credit_note,
    }
    entries.value.push({ key: nextKey++, type: 'document', doc })
}

function removeEntry(i) { entries.value.splice(i, 1) }

/** Den offenen Rest in diese Position nehmen — Betrag und Richtung passen sich an */
function takeRest(e) {
    const want = round2(effect(e) + rest.value)
    e.amount = Math.abs(want)
    if (want !== 0) e.refund = want > 0
    checkTax(e)
}

function docKey(d) { return `${d.target_type || d.type}:${d.target_id ?? d.id}` }

function entryTitle(e) {
    if (e.type === 'account') return t('BankingView.splitBooking.accountTitle')
    if (e.type === 'document') return t(e.doc.target_type === 'ar' ? 'BankingView.splitBooking.docAr' : 'BankingView.splitBooking.docAp')
    return t(e.refund ? 'BankingView.splitBooking.newCreditNote' : 'BankingView.splitBooking.newInvoice')
}
function entryIcon(e) {
    return { new_ap: 'mdi-file-document-plus', document: 'mdi-file-check-outline', account: 'mdi-percent-outline' }[e.type]
}

// ── Lieferant je Rechnung ────────────────────────────────────────────────────
const vendorTimers = {}

function vendorTitle(v) { return v ? (v.vendornumber ? `${v.name} (${v.vendornumber})` : v.name) : '' }

// Der gewählte Lieferant bleibt immer in der Liste, sonst stünde nur seine ID im Feld
function vendorItems(e) {
    const base = e.vendors.length ? e.vendors : (knownVendor.value ? [knownVendor.value] : [])
    return e.vendor && !base.some(v => v.id === e.vendor.id) ? [e.vendor, ...base] : base
}

function onVendorSearch(e, q) {
    clearTimeout(vendorTimers[e.key])
    if (!q || q.length < 2 || q === vendorTitle(e.vendor)) return
    vendorTimers[e.key] = setTimeout(async () => {
        e.searching = true
        try { e.vendors = await searchVendors(q) } finally { e.searching = false }
    }, 300)
}

/** Aufwandskonto und Steuersatz des Lieferanten vorbelegen, sofern noch nichts gewählt ist */
async function onVendorPicked(e, vendor) {
    if (!vendor) return
    try {
        const res   = await matching.suggestExpenseAccount(vendor.id)
        const first = e.lines[0]
        if (e.vendor?.id !== vendor.id || !res?.account || !first || first.account) return
        first.account = res.account
        first.tax     = res.rate != null ? Math.round(Number(res.rate)) : 19
    } catch { /* Vorschlag ist Komfort — das Konto lässt sich von Hand wählen */ }
}

// ── Konten und Steuer ────────────────────────────────────────────────────────
async function findAccounts(q) {
    const rows = await searchAccounts(q)
    return rows.map(a => ({ id: a.id, accno: a.accno, description: a.description, tax_id: a.tax_id, tax_rate: a.tax_rate }))
}

/** Konto-Positionen rechnen mit Steuerschlüsseln: Ausgabe = Vorsteuer, Einnahme = Umsatzsteuer */
function accountTaxes(e) {
    const kind = e.refund ? 'income' : 'expense'
    return [
        { value: 0, rate: 0, title: t('BankingView.split.taxNone') },
        ...taxes.value.filter(x => x.kind === kind).map(x => ({
            value: Number(x.tax_id), rate: Number(x.rate),
            title: `${Math.round(Number(x.rate) * 100)} % ${x.taxdescription || ''}`.trim(),
        })),
    ]
}

/** Nach dem Wechsel Ausgabe ↔ Einnahme passt der Steuerschlüssel nicht mehr */
function checkTax(e) {
    if (e.type !== 'account') return
    const valid = accountTaxes(e)
    e.lines.forEach(l => { if (!valid.some(x => x.value === l.tax)) l.tax = 0 })
}

function defaultTax(e, account) {
    if (e.type === 'account') {
        const id = Number(account?.tax_id) || 0
        return accountTaxes(e).some(x => x.value === id) ? id : 0
    }
    const pct = Math.round(Number(account?.tax_rate) * 100)
    return RATES.some(r => r.value === pct) ? pct : 19
}

// ── Vorhandene Belege suchen ─────────────────────────────────────────────────
const searching  = ref(false)
const searchType = ref('ap')
const searchText = ref('')
const searchHits = ref([])
const searchDone = ref(false)
let   searchTimer = null

watch([searchText, searchType], () => {
    clearTimeout(searchTimer)
    searchHits.value = []
    searchDone.value = false
    const q = (searchText.value || '').trim()
    if (q.length < 2) return
    searchTimer = setTimeout(async () => {
        const type = searchType.value
        await matching.fetchOpenInvoices(type, q)
        // Antwort einer überholten Suche verwerfen
        if (type !== searchType.value || q !== (searchText.value || '').trim()) return
        searchHits.value = matching.openInvoices.value.filter(d => d.transdate <= props.transaction.transdate)
        searchDone.value = true
    }, 350)
})

// ── Öffnen ───────────────────────────────────────────────────────────────────
watch(() => props.modelValue, open => { if (open && props.transaction) load() }, { immediate: true })

async function load() {
    const bt = props.transaction
    loading.value = true
    entries.value = []
    restored.value = false
    hasDocuments.value = !!bt.has_document
    searchType.value = isOutgoing.value ? 'ap' : 'ar'
    try {
        const [options, contact] = await Promise.all([
            matching.fetchChartBookingOptions(bt.id),
            matching.suggestTransactionContact(bt.id, 'vendor'),
            matching.fetchOpenInvoices('ap', `BANK-${bt.id}`),
        ])
        if (props.transaction?.id !== bt.id) return
        taxes.value = options.taxes || []
        const fee = (options.templates || []).find(x => x.key === 'bank_fees' && x.chart_id)
        feeAccount.value  = fee ? { id: fee.chart_id, accno: fee.accno, description: fee.chart_description, tax_id: fee.tax_id, tax_rate: fee.tax_rate } : null
        knownVendor.value = contact ? { id: contact.id, name: contact.name, vendornumber: contact.number } : null

        props.docs.forEach(addDocument)
        // Rechnungen einer rückgängig gemachten Buchung dieses Umsatzes
        const own = new RegExp(`^BANK-${bt.id}(-\\d+)?$`, 'i')
        const left = matching.openInvoices.value.filter(d => own.test(d.invnumber))
        left.forEach(addDocument)
        restored.value = left.length > 0

        if (!entries.value.length) addInvoice(knownVendor.value)
    } catch (e) {
        alerts.error(e.message)
    } finally {
        loading.value = false
    }
}

function onDocuments(count) {
    hasDocuments.value = count > 0
    emit('documents', props.transaction.id, count)
}

// ── Buchen ───────────────────────────────────────────────────────────────────
/** Eine einzelne Position trägt immer den ganzen Betrag der Karte */
function lineGross(e, l) { return Number(e.lines.length === 1 ? e.amount : l.gross) }
function filesOf(e) { return (Array.isArray(e.files) ? e.files : [e.files]).filter(Boolean) }

async function book() {
    if (problem.value || saving.value) return
    // Wie beim einzelnen Dialog: ohne Beleg nachfragen, aber nicht blockieren.
    // Die Abrechnung am Umsatz zählt für alle Positionen.
    if (!hasDocuments.value && entries.value.some(e => e.type === 'new_ap' && !filesOf(e).length)) {
        const res = await alerts.question(
            t('BankingView.splitBooking.noDocumentConfirm'),
            t('BankingView.reconciliation.noDocumentTitle'),
            t('BankingView.reconciliation.noDocumentContinue'),
            t('BankingView.reconciliation.cancel')
        )
        if (!res.isConfirmed) return
    }
    saving.value = true
    try {
        const payload = []
        for (const e of entries.value) {
            if (e.type === 'document') {
                payload.push({ type: 'document', target_type: e.doc.target_type, target_id: e.doc.target_id })
            } else if (e.type === 'account') {
                e.lines.forEach(l => payload.push({
                    type: 'account', chart_id: l.account.id, gross: lineGross(e, l),
                    tax_id: Number(l.tax) || 0, direction: e.refund ? 'income' : 'expense',
                }))
            } else {
                payload.push({
                    type: 'new_ap', vendor_id: e.vendor.id, invnumber: (e.invnumber || '').trim() || undefined, credit_note: e.refund,
                    lines: e.lines.map(l => ({ expense_chart_id: l.account.id, gross: lineGross(e, l), rate: Number(l.tax ?? 19) })),
                    documents: await Promise.all(filesOf(e).map(async f => ({
                        filename: f.name, mime_type: f.type || 'application/octet-stream', file_base64: await fileToBase64(f),
                    }))),
                })
            }
        }
        const res = await matching.bookTransactionSplit({ bank_transaction_id: props.transaction.id, entries: payload })
        alerts.success(t('BankingView.splitBooking.success', { count: res.entry_count, beleg: res.beleg }))
        if (res.doc_warning) alerts.error(t('BankingView.reconciliation.documentFailed', { reason: res.doc_warning }))
        emit('done')
        show.value = false
    } catch (e) {
        alerts.error(e.message)
    } finally {
        saving.value = false
    }
}

function reset() {
    entries.value = []; taxes.value = []; feeAccount.value = null; knownVendor.value = null
    searching.value = false; searchText.value = ''; restored.value = false
}

function formatCurrency(v) { return new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(Number(v) || 0) }
function formatDate(d) { return d ? new Date(d).toLocaleDateString('de-DE') : '—' }
</script>

<style scoped>
.purpose { white-space: normal; }
.split-entry { margin-bottom: var(--oserp-gap); }
.entry-row {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    margin-bottom: var(--oserp-gap);
}
.entry-row__kind   { flex: 0 0 auto; }
.entry-row__amount { flex: 1 1 150px; max-width: 200px; }
.entry-row__vendor { flex: 1 1 260px; min-width: 0; }
.entry-row__number { flex: 1 1 180px; }
.search-hits { max-height: 260px; overflow-y: auto; }
/* Kontaktname darf schrumpfen und kürzt mit Ellipse, Nummer und Betrag bleiben ganz */
.doc-contact { min-width: 0; }
</style>
