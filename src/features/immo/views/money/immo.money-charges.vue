<!-- src/features/immo/views/money/immo.money-charges.vue -->
<!--
    Sollstellung: Monatslauf (Vorschau, dann Erzeugen) und Liste aller Sollstellungen mit Filtern, Stornieren, Ausbuchen
    und manuellen Sollstellungen. Der Lauf ist wiederholbar: schon erzeugte Posten werden nicht doppelt angelegt.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.money.charges.title')" :subtitle="t('immo.money.charges.subtitle')">
            <template #actions>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-plus" :disabled="!store.can('charge.write')" @click="manual_open = true">{{ t('immo.money.manual.title') }}</v-btn>
            </template>
        </page-header>
        <money-tabs />

        <money-owner-gate>
            <v-alert v-if="!store.can('payment.read')" type="warning" variant="tonal">{{ t('immo.money.no_right') }}</v-alert>
            <template v-else>
                <section-card :title="t('immo.money.charges.run')" icon="mdi-calendar-sync-outline">
                    <p class="immo-money-ch__hint">{{ t('immo.money.charges.run_hint') }}</p>
                    <v-row density="compact">
                        <v-col cols="12" sm="4" md="3"><v-text-field v-model="run_month" type="month" :label="t('immo.money.charges.month')" hide-details /></v-col>
                        <v-col cols="12" sm="4" md="3"><v-text-field v-model="run_months" type="number" min="1" max="12" :label="t('immo.money.charges.months')" hide-details /></v-col>
                        <v-col cols="12" sm="4" md="3" class="immo-money-ch__horizon"><v-checkbox v-model="ignore_horizon" :label="t('immo.money.charges.horizon')" hide-details /></v-col>
                        <v-col cols="12" md="3" class="immo-money-ch__runbtns">
                            <v-btn variant="tonal" prepend-icon="mdi-eye-outline" :loading="busy && !preview" :disabled="!store.can('charge.write')" @click="doPreview">{{ t('immo.money.charges.preview') }}</v-btn>
                        </v-col>
                    </v-row>

                    <template v-if="preview">
                        <v-alert v-if="!preview.charges?.length" type="info" variant="tonal" class="mt-3">{{ t('immo.money.charges.nothing_new', { n: preview.skipped || 0 }) }}</v-alert>
                        <template v-else>
                            <p class="immo-money-ch__sum">{{ t('immo.money.charges.preview_sum', { n: preview.charges.length, amount: formatMoney(preview.total_gross), skipped: preview.skipped || 0 }) }}</p>
                            <v-alert v-for="(w, i) in preview.warnings || []" :key="'w' + i" type="warning" variant="tonal" density="compact" class="mb-2">{{ warnText(w) }}</v-alert>
                            <v-alert v-if="(preview.corrections_needed || []).length" type="warning" variant="tonal" density="compact" class="mb-2">{{ t('immo.money.charges.corrections', { n: preview.corrections_needed.length }) }}</v-alert>
                            <div class="immo-money-ch__scroll">
                                <v-table density="compact">
                                    <thead><tr><th>{{ t('immo.money.contract') }}</th><th>{{ t('immo.money.plan.item') }}</th><th>{{ t('immo.money.charges.period') }}</th><th class="text-end">{{ t('immo.money.plan.due') }}</th><th class="text-end">{{ t('immo.money.amount') }}</th></tr></thead>
                                    <tbody>
                                        <tr v-for="(c, i) in preview.charges" :key="i">
                                            <td>{{ contract_names[c.contract_id] || '#' + c.contract_id }}</td>
                                            <td>{{ kindLabel(c.kind) }}</td>
                                            <td>{{ periodLabel(c.period_from, c.period_to) }}<span v-if="Number(c.factor) !== 1" class="immo-money-ch__factor"> ({{ t('immo.money.charges.factor', { f: formatNumber(c.factor, 4) }) }})</span></td>
                                            <td class="text-end">{{ formatDate(c.due_date) }}</td>
                                            <td class="text-end"><money-amount :value="c.gross" /></td>
                                        </tr>
                                    </tbody>
                                </v-table>
                            </div>
                            <div class="immo-money-ch__go">
                                <v-btn color="primary" variant="flat" prepend-icon="mdi-check" :loading="running" :disabled="!store.can('charge.write')" @click="doRun">{{ t('immo.money.charges.create', { n: preview.charges.length }) }}</v-btn>
                                <span class="immo-money-ch__hint">{{ t('immo.money.charges.law') }}</span>
                            </div>
                        </template>
                    </template>
                </section-card>

                <section-card :title="t('immo.money.charges.list')" icon="mdi-format-list-checks" class="mt-4" plain>
                    <div class="immo-money-ch__filters">
                        <v-select v-model="f_status" :items="status_items" :label="t('immo.money.status')" clearable hide-details density="compact" class="immo-money-ch__f" />
                        <v-select v-model="f_kind" :items="kind_items" :label="t('immo.money.plan.item')" clearable hide-details density="compact" class="immo-money-ch__f" />
                        <v-text-field v-model="f_from" type="date" :label="t('immo.money.charges.from')" hide-details density="compact" class="immo-money-ch__f" />
                        <v-text-field v-model="f_to" type="date" :label="t('immo.money.charges.to')" hide-details density="compact" class="immo-money-ch__f" />
                    </div>
                    <v-progress-linear v-if="list_loading" indeterminate />
                    <v-alert v-if="list_error" type="error" variant="tonal" class="ma-3">{{ store.errorText(list_error) }}</v-alert>
                    <div v-else-if="!list_loading && !rows.length" class="immo-money-ch__empty">{{ t('immo.money.charges.none') }}</div>
                    <div v-else class="immo-money-ch__scroll">
                        <v-table density="compact">
                            <thead>
                                <tr>
                                    <th>{{ t('immo.money.plan.due') }}</th><th>{{ t('immo.money.contract') }}</th><th>{{ t('immo.money.plan.item') }}</th><th>{{ t('immo.money.charges.period') }}</th>
                                    <th class="text-end">{{ t('immo.money.amount') }}</th><th class="text-end">{{ t('immo.money.charges.paid') }}</th><th>{{ t('immo.money.status') }}</th><th />
                                </tr>
                            </thead>
                            <tbody>
                                <tr v-for="r in rows" :key="r.key">
                                    <td>{{ formatDate(r.values.due_date) }}</td>
                                    <td><router-link :to="{ name: 'immo-money-account', params: { id: String(r.values.contract_id) } }">{{ r.labels.contract_id }}</router-link></td>
                                    <td>{{ r.labels.charge_kind_code }}</td>
                                    <td>{{ periodLabel(r.values.period_from, r.values.period_to) }}</td>
                                    <td class="text-end"><money-amount :value="r.values.gross_amount" /></td>
                                    <td class="text-end"><money-amount :value="r.values.allocated_amount" /></td>
                                    <td><v-chip size="x-small" variant="tonal" :color="stateOf(r).color">{{ stateOf(r).text }}</v-chip></td>
                                    <td class="text-end">
                                        <v-menu v-if="['open', 'deferred', 'on_hold', 'disputed'].includes(r.values.status_code) && openAmount(r) > 0.004">
                                            <template #activator="{ props: m }"><v-btn v-bind="m" icon="mdi-dots-vertical" size="small" variant="text" :aria-label="t('immo.money.actions')" /></template>
                                            <v-list density="compact">
                                                <v-list-item prepend-icon="mdi-cancel" :title="t('immo.money.charge.cancel_title')" :disabled="!store.can('charge.write')" @click="openCharge('cancel', r)" />
                                                <v-list-item prepend-icon="mdi-eraser" :title="t('immo.money.charge.writeoff_title')" :disabled="!store.can('charge.write')" @click="openCharge('writeoff', r)" />
                                            </v-list>
                                        </v-menu>
                                    </td>
                                </tr>
                            </tbody>
                        </v-table>
                    </div>
                    <div class="immo-money-ch__pager">
                        <span>{{ t('immo.money.page_of', { from: total ? offset + 1 : 0, to: Math.min(offset + limit, total), total }) }}</span>
                        <v-btn icon="mdi-chevron-left" variant="text" size="small" :disabled="offset === 0" :aria-label="t('immo.money.prev_page')" @click="offset = Math.max(0, offset - limit)" />
                        <v-btn icon="mdi-chevron-right" variant="text" size="small" :disabled="offset + limit >= total" :aria-label="t('immo.money.next_page')" @click="offset += limit" />
                    </div>
                </section-card>
            </template>
        </money-owner-gate>

        <money-charge-dialog v-model="charge_open" :mode="charge_mode" :charge="charge_sel" @done="loadList" />
        <money-manual-charge-dialog v-model="manual_open" @saved="loadList" />
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import MoneyTabs from '../../components/money/money-tabs.vue'
import MoneyOwnerGate from '../../components/money/money-owner-gate.vue'
import MoneyAmount from '../../components/money/money-amount.vue'
import MoneyChargeDialog from '../../components/money/money-charge-dialog.vue'
import MoneyManualChargeDialog from '../../components/money/money-manual-charge-dialog.vue'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import { catItems, catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { addMonths, kindLabel, monthEnd, monthStart, periodLabel, todayIso, useMoneyRun } from '../../composables/useMoney.js'

const { t } = useI18n()
const { store, busy, run } = useMoneyRun()

// Monatslauf
const run_month = ref(addMonths(monthStart(todayIso()), 1).slice(0, 7))
const run_months = ref(1)
const ignore_horizon = ref(false)
const preview = ref(null)
const running = ref(false)
const contract_names = ref({})
const run_period = () => ({ period_from: `${run_month.value}-01`, period_to: monthEnd(addMonths(`${run_month.value}-01`, Math.max(1, Number(run_months.value) || 1) - 1)) })

async function doPreview() {
    const res = await run('immo_api_charges_generate', { ...run_period(), owner_id: store.owner_id, dry_run: true, ignore_horizon: ignore_horizon.value })
    if (!res) return
    preview.value = res
    const ids = [...new Set((res.charges || []).map(c => c.contract_id))]
    if (ids.length) {
        try {
            const l = await store.immoCall('entityLookup', { entity: 'contracts_immo', ids, limit: 200 })
            contract_names.value = { ...contract_names.value, ...Object.fromEntries((l.items || []).map(i => [i.key, i.label])) }
        } catch { /* Nummern genügen */ }
    }
}
async function doRun() {
    running.value = true
    try {
        const res = await store.immoCall('immo_api_charges_generate', { ...run_period(), owner_id: store.owner_id, ignore_horizon: ignore_horizon.value })
        toast.success(t('immo.money.charges.created', { n: res.created ?? 0 }))
        preview.value = null
        await loadList()
    } catch (e) {
        store.showError(e)
    } finally {
        running.value = false
    }
}
function warnText(w) { return typeof w === 'string' ? w : (w?.text || w?.message || JSON.stringify(w)) }

// Liste
const rows = ref([])
const total = ref(0)
const offset = ref(0)
const limit = 25
const list_loading = ref(false)
const list_error = ref(null)
const f_status = ref(null)
const f_kind = ref(null)
const f_from = ref('')
const f_to = ref('')
const status_items = computed(() => catItems('charge_statuses_immo'))
const kind_items = computed(() => catItems('charge_kinds_immo'))
const openAmount = (r) => Number(r.values.gross_amount) - Number(r.values.allocated_amount || 0)
// "Offen" heißt in der Datenbank auch bezahlt oder teilbezahlt: Anzeige aus den Zuordnungen
function stateOf(r) {
    const s = r.values.status_code
    if (s !== 'open') return { text: catLabel('charge_statuses_immo', s, s).replace(/\s*\(.*\)$/, ''), color: s === 'cancelled' || s === 'written_off' ? undefined : 'warning' }
    if (openAmount(r) <= 0.004) return { text: t('immo.money.charges.state.paid'), color: 'success' }
    if (Number(r.values.allocated_amount) > 0) return { text: t('immo.money.charges.state.part'), color: 'warning' }
    return { text: t('immo.money.charges.state.open'), color: 'error' }
}

async function loadList() {
    if (!store.owner_id) return
    list_loading.value = true
    list_error.value = null
    const filter = [{ column: 'owner_id', op: 'eq', value: store.owner_id }]
    if (f_status.value) filter.push({ column: 'status_code', op: 'eq', value: f_status.value })
    if (f_kind.value) filter.push({ column: 'charge_kind_code', op: 'eq', value: f_kind.value })
    if (f_from.value) filter.push({ column: 'due_date', op: 'gte', value: f_from.value })
    if (f_to.value) filter.push({ column: 'due_date', op: 'lte', value: f_to.value })
    try {
        const res = await store.immoCall('entityList', { entity: 'charges_immo', filter, limit, offset: offset.value, columns: ['contract_id', 'charge_kind_code', 'period_from', 'period_to', 'due_date', 'gross_amount', 'allocated_amount', 'status_code'], sort: [{ column: 'due_date', dir: 'desc' }, { column: 'contract_id', dir: 'asc' }] })
        rows.value = (res.rows || []).map(r => ({ ...r, labels: Array.isArray(r.labels) ? {} : r.labels, values: Array.isArray(r.values) ? {} : r.values }))
        total.value = res.total || 0
    } catch (e) {
        list_error.value = e
    } finally {
        list_loading.value = false
    }
}

// Stornieren / Ausbuchen
const charge_open = ref(false)
const charge_mode = ref('cancel')
const charge_sel = ref(null)
const manual_open = ref(false)
function openCharge(mode, r) {
    charge_mode.value = mode
    charge_sel.value = { id: r.key, label: `${r.labels.contract_id} · ${r.labels.charge_kind_code} · ${periodLabel(r.values.period_from, r.values.period_to)}`, open: Number(r.values.gross_amount) - Number(r.values.allocated_amount || 0) }
    charge_open.value = true
}

watch([f_status, f_kind, f_from, f_to], () => { offset.value = 0; loadList() })
watch(offset, loadList)
watch(() => store.owner_id, () => { preview.value = null; offset.value = 0; loadList() })
onMounted(() => { ['charge_statuses_immo', 'charge_kinds_immo', 'write_off_reasons_immo'].forEach(ensureCatalog); loadList() })
</script>

<style scoped>
.immo-money-ch__hint { margin: 0 0 var(--oserp-gap); font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-money-ch__horizon { display: flex; align-items: center; }
.immo-money-ch__runbtns { display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.immo-money-ch__sum { margin: var(--oserp-gap) 0; font-weight: 600; }
.immo-money-ch__scroll { overflow-x: auto; }
.immo-money-ch__go { display: flex; align-items: center; flex-wrap: wrap; gap: var(--oserp-gap); margin-top: var(--oserp-gap); }
.immo-money-ch__factor { font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-ch__filters { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); padding: var(--oserp-gap-lg); }
.immo-money-ch__f { flex: 1 1 160px; max-width: 240px; }
.immo-money-ch__empty { padding: var(--oserp-gap-xl); text-align: center; color: var(--oserp-text-muted); }
.immo-money-ch__pager { display: flex; align-items: center; justify-content: flex-end; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) var(--oserp-gap-lg); font-size: 0.875rem; color: var(--oserp-text-muted); }
</style>
