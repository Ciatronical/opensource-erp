<!-- src/features/banking/components/tx-filter-bar.component.vue -->
<!--
    Filterleiste für Bankumsätze nach dem Vorbild der Umsatzliste im Banking: Suche (Name, Zweck, Betrag mit ">500",
    "<=50", "100-200") mit Suchhilfe und Rückmeldung, Zeitraum als Monat/Jahr/Gesamt mit Blätterpfeilen, dazu freie
    Datumsfelder. Links ist Platz für die Statusauswahl der einbindenden Seite (Standard-Slot).

    v-model:search (Suchtext), v-model:from, v-model:to (JJJJ-MM-TT, leer = offen)
    Die Suche selbst führt die Seite aus (matchesTxSearch aus useTxSearch.js).
-->
<template>
    <div class="tx-filter-bar">
        <slot />
        <v-text-field
            :model-value="search"
            :placeholder="t('BankingView.transactions.searchPlaceholder')"
            prepend-inner-icon="mdi-magnify"
            density="compact"
            variant="outlined"
            rounded="lg"
            hide-details
            clearable
            class="tx-filter-bar__search"
            @update:model-value="emit('update:search', $event || '')"
        >
            <template #append-inner>
                <v-menu :close-on-content-click="false" location="bottom end">
                    <template #activator="{ props: menu }">
                        <v-icon v-bind="menu" icon="mdi-help-circle-outline" size="small" class="tx-filter-bar__help" :title="t('BankingView.transactions.searchHelpTitle')" />
                    </template>
                    <v-card min-width="380" rounded="lg">
                        <v-card-title class="tx-filter-bar__help-title">{{ t('BankingView.transactions.searchHelpTitle') }}</v-card-title>
                        <v-divider />
                        <v-list density="compact">
                            <v-list-item v-for="ex in examples" :key="ex.q" @click="emit('update:search', ex.q)">
                                <template #prepend>
                                    <v-chip size="x-small" label variant="tonal" color="primary" class="tx-filter-bar__example">{{ ex.q }}</v-chip>
                                </template>
                                <v-list-item-title class="tx-filter-bar__example-text">{{ ex.desc }}</v-list-item-title>
                            </v-list-item>
                        </v-list>
                        <v-divider />
                        <div class="tx-filter-bar__help-foot">{{ t('BankingView.transactions.searchHelpFooter') }}</div>
                    </v-card>
                </v-menu>
            </template>
        </v-text-field>
        <v-chip v-if="hint" size="small" variant="tonal" color="primary" prepend-icon="mdi-cash-multiple">{{ hint }}</v-chip>
        <v-spacer />
        <period-picker v-model:mode="period_mode" v-model:year="period_year" v-model:month="period_month" />
        <v-text-field
            :model-value="from"
            :label="t('BankingView.transactions.fromDate')"
            type="date"
            density="compact"
            variant="outlined"
            rounded="lg"
            hide-details
            class="tx-filter-bar__date"
            @update:model-value="emit('update:from', $event || '')"
        />
        <v-text-field
            :model-value="to"
            :label="t('BankingView.transactions.toDate')"
            type="date"
            density="compact"
            variant="outlined"
            rounded="lg"
            hide-details
            class="tx-filter-bar__date"
            @update:model-value="emit('update:to', $event || '')"
        />
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PeriodPicker from './kasse.period-picker.component.vue'
import { txSearchAmountHint } from '../composables/useTxSearch.js'

const props = defineProps({
    search: { type: String, default: '' },
    from: { type: String, default: '' },
    to: { type: String, default: '' },
})
const emit = defineEmits(['update:search', 'update:from', 'update:to'])
const { t, locale } = useI18n()

// Die Suchbegriffe sind bewusst nicht übersetzt: Operatoren und Zahlenformat sind in jeder Sprache gleich.
const examples = computed(() => [
    { q: '159,03', desc: t('BankingView.transactions.searchExampleExact') },
    { q: '>500', desc: t('BankingView.transactions.searchExampleGreater') },
    { q: '<=50', desc: t('BankingView.transactions.searchExampleLess') },
    { q: '100-200', desc: t('BankingView.transactions.searchExampleRange') },
])

const money = (value) => new Intl.NumberFormat(locale.value, { style: 'currency', currency: 'EUR' }).format(value)

const hint = computed(() => {
    const h = txSearchAmountHint(props.search)
    if (!h) return null
    if (h.kind === 'range') return t('BankingView.transactions.searchHintRange', { from: money(h.from), to: money(h.to) })
    if (h.kind === 'compare') return t('BankingView.transactions.searchHintCompare', { op: h.op, amount: money(h.amount) })
    return t('BankingView.transactions.searchHintExact', { amount: money(h.amount) })
})

// ── Zeitraumwähler ↔ Datumsfelder ─────────────────────────
function periodRange(mode, year, month) {
    if (mode === 'all') return ['', '']
    if (mode === 'year') return [`${year}-01-01`, `${year}-12-31`]
    const m = String(month + 1).padStart(2, '0')
    const last = new Date(year, month + 1, 0).getDate()
    return [`${year}-${m}-01`, `${year}-${m}-${String(last).padStart(2, '0')}`]
}

// Welcher Wähler-Stand entspricht den Datumsfeldern? null = freier Zeitraum (der Wähler bleibt, wie er ist)
function periodOf(from, to) {
    if (!from && !to) return { mode: 'all' }
    const m = String(from || '').match(/^(\d{4})-(\d{2})-01$/)
    if (!m) return null
    const year = parseInt(m[1], 10)
    const month = parseInt(m[2], 10) - 1
    const [y_from, y_to] = periodRange('year', year, 0)
    const [m_from, m_to] = periodRange('month', year, month)
    if (from === y_from && to === y_to) return { mode: 'year', year }
    if (from === m_from && to === m_to) return { mode: 'month', year, month }
    return null
}

const start = periodOf(props.from, props.to)
const period_mode = ref(start?.mode || 'all')
const period_year = ref(start?.year ?? new Date().getFullYear())
const period_month = ref(start?.month ?? new Date().getMonth())

// Wähler → Datumsfelder (nur melden, wenn sich wirklich etwas ändert)
watch([period_mode, period_year, period_month], ([mode, year, month]) => {
    const [from, to] = periodRange(mode, year, month)
    if (props.from !== from) emit('update:from', from)
    if (props.to !== to) emit('update:to', to)
})

// Datumsfelder → Wähler: passt ein frei eingegebener Zeitraum auf einen Monat oder ein Jahr, springt der Wähler mit
watch(() => [props.from, props.to], ([from, to]) => {
    const p = periodOf(from, to)
    if (!p) return
    period_mode.value = p.mode
    if (p.year !== undefined) period_year.value = p.year
    if (p.month !== undefined) period_month.value = p.month
})
</script>

<style scoped>
.tx-filter-bar { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap); }
.tx-filter-bar__search { flex: 1 1 220px; max-width: 320px; }
.tx-filter-bar__date { flex: 0 0 170px; max-width: 170px; }
.tx-filter-bar__help { cursor: pointer; color: var(--oserp-text-muted); }
.tx-filter-bar__help-title { padding: var(--oserp-gap-sm) var(--oserp-gap-lg); font-size: 0.875rem; font-weight: 600; }
.tx-filter-bar__help-foot { padding: var(--oserp-gap-sm) var(--oserp-gap); font-size: 0.75rem; color: var(--oserp-text-muted); }
.tx-filter-bar__example { margin-right: var(--oserp-gap); font-weight: 700; }
.tx-filter-bar__example-text { font-size: 0.75rem; }
</style>
