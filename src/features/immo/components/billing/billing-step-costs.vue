<!-- src/features/immo/components/billing/billing-step-costs.vue -->
<!--
    Schritt 2 – Kosten: Kostenpositionen je Kostenart mit Betrag, Zeitraum, angesetztem Anteil, Verteilerschlüssel und Beleg; Vorjahresvergleich
    (getCostOverview); anlegen, ändern, löschen, aus ERP-Eingangsrechnung oder KI-Vorschlag übernehmen. Alle Zahlen liefert die Datenbank.
-->
<template>
    <div>
        <section-card :title="t('immo.bill.costs.title')" icon="mdi-receipt-text-outline">
            <template #actions>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-plus" class="immo-bill-touch" data-bill="cost-add" :disabled="!can_edit" @click="openDialog(null)">{{ t('immo.bill.costs.add') }}</v-btn>
                <v-menu>
                    <template #activator="{ props: m }"><v-btn v-bind="m" variant="tonal" size="small" append-icon="mdi-menu-down" class="immo-bill-touch">{{ t('immo.bill.costs.take_over') }}</v-btn></template>
                    <v-list density="comfortable">
                        <v-list-item data-bill="from-ap" prepend-icon="mdi-file-document-outline" :title="t('immo.bill.costs.from_ap')" :disabled="!can_edit" @click="ap_open = true" />
                        <v-list-item prepend-icon="mdi-creation-outline" :title="t('immo.bill.costs.from_proposal')" :disabled="!can_edit" @click="proposal_open = true" />
                        <v-list-item prepend-icon="mdi-file-upload-outline" :title="t('immo.bill.costs.upload')" @click="upload_open = true" />
                    </v-list>
                </v-menu>
            </template>
            <p class="immo-bill-step__intro">{{ t('immo.bill.costs.intro') }}</p>
            <v-alert v-if="!can_edit" type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.bill.locked_hint') }}</v-alert>

            <v-alert v-if="missing_types.length" type="warning" variant="tonal" class="mb-3" icon="mdi-help-circle-outline">
                <strong>{{ t('immo.bill.costs.missing_title') }}</strong>
                <div class="immo-bill-step__sub">{{ t('immo.bill.costs.missing_text') }}</div>
                <div class="immo-bill-costs__chips">
                    <v-chip v-for="c in missing_types" :key="c" size="small" variant="outlined" :prepend-icon="can_edit ? 'mdi-plus' : undefined" :disabled="!can_edit" @click="openDialog(null, { cost_type_code: c })">{{ typeName(c) }}</v-chip>
                </div>
            </v-alert>

            <div v-if="!groups.length" class="immo-bill-costs__empty">
                <v-icon size="40" color="primary">mdi-receipt-text-plus-outline</v-icon>
                <p>{{ t('immo.bill.costs.empty') }}</p>
            </div>
            <div v-else class="immo-bill-step__scroll">
                <v-table density="comfortable" class="immo-bill-costs__table">
                    <thead>
                        <tr>
                            <th>{{ t('immo.bill.costs.col_type') }}</th>
                            <th class="text-end">{{ t('immo.bill.costs.col_amount') }}</th>
                            <th class="text-end">{{ t('immo.bill.costs.col_prior') }}</th>
                            <th>{{ t('immo.bill.costs.col_key') }}</th>
                            <th class="text-end">{{ t('immo.bill.costs.col_allocable') }}</th>
                            <th />
                        </tr>
                    </thead>
                    <tbody>
                        <template v-for="g in groups" :key="g.code">
                            <tr class="immo-bill-costs__type" :data-cost-type="g.code" @click="toggle(g.code)">
                                <td>
                                    <v-icon size="small">{{ open[g.code] ? 'mdi-chevron-down' : 'mdi-chevron-right' }}</v-icon>
                                    <strong>{{ g.name }}</strong>
                                    <v-chip v-if="g.outlier" size="x-small" color="warning" variant="tonal" class="ml-2">{{ t('immo.bill.costs.outlier') }}</v-chip>
                                    <v-chip v-if="g.provisional" size="x-small" color="warning" variant="tonal" class="ml-2">{{ t('immo.bill.costs.provisional', { n: g.provisional }) }}</v-chip>
                                    <v-chip v-if="g.no_doc" size="x-small" variant="tonal" class="ml-2" prepend-icon="mdi-paperclip-off">{{ t('immo.bill.costs.no_doc', { n: g.no_doc }) }}</v-chip>
                                </td>
                                <td class="immo-bill-step__num">{{ formatMoney(g.amount) }}</td>
                                <td class="immo-bill-step__num">
                                    <template v-if="g.prior !== null && g.prior !== undefined">{{ formatMoney(g.prior) }}<div v-if="g.change_pct !== null && g.change_pct !== undefined" class="immo-bill-step__sub" :class="{ 'immo-bill-costs__up': g.outlier }">{{ g.change_pct > 0 ? '+' : '' }}{{ formatNumber(g.change_pct, 1) }} %</div></template>
                                    <span v-else class="immo-bill-step__sub">{{ g.is_new ? t('immo.bill.costs.new') : '–' }}</span>
                                </td>
                                <td>{{ g.key_text || '–' }}</td>
                                <td class="immo-bill-step__num">
                                    <template v-if="g.allocable !== null">{{ formatMoney(g.allocable) }}<div v-if="g.non_allocable" class="immo-bill-step__sub">{{ t('immo.bill.costs.non_allocable', { amount: formatMoney(g.non_allocable) }) }}</div></template>
                                    <span v-else class="immo-bill-step__sub">{{ t('immo.bill.costs.not_calculated') }}</span>
                                </td>
                                <td />
                            </tr>
                            <template v-if="open[g.code]">
                                <tr v-for="it in g.items" :key="it.cost_item_id" class="immo-bill-costs__item" :class="{ 'immo-bill-costs__item--focus': focus_id === it.cost_item_id }" :data-cost-item="it.cost_item_id">
                                    <td>
                                        <div class="immo-bill-costs__title">{{ it.title || '–' }}<span v-if="it.invoice_no" class="immo-bill-step__sub"> · {{ it.invoice_no }}</span></div>
                                        <div class="immo-bill-step__sub">{{ formatDate(it.period_from) }} – {{ formatDate(it.period_to) }}<template v-if="it.principle"> · {{ catLabel('cost_principles_immo', it.principle, it.principle) }}</template></div>
                                        <div v-if="it.is_prorated" class="immo-bill-costs__prorated">
                                            <v-icon size="small" color="info">mdi-calendar-range</v-icon>
                                            {{ t('immo.bill.costs.prorated', { days_in: it.days_in, days_total: it.days_total, rest: formatMoney(it.amount_rest) }) }}<div class="immo-bill-step__sub">{{ t('immo.bill.costs.prorated_why', { days_rest: it.days_rest ?? 0 }) }}</div>
                                        </div>
                                    </td>
                                    <td class="immo-bill-step__num">
                                        {{ formatMoney(it.amount_applied ?? it.amount_gross) }}
                                        <div v-if="it.is_prorated" class="immo-bill-step__sub">{{ t('immo.bill.costs.of_total', { amount: formatMoney(it.amount_full) }) }}</div>
                                    </td>
                                    <td />
                                    <td>
                                        <div v-if="it.allocation_key?.name" class="immo-bill-step__sub">{{ it.allocation_key.name }}</div>
                                        <v-chip v-if="it.has_document === false || (it.has_document === undefined && no_doc_ids.has(it.cost_item_id))" size="x-small" variant="tonal" color="warning" prepend-icon="mdi-paperclip-off">{{ t('immo.bill.costs.doc_missing') }}</v-chip>
                                        <v-chip v-else size="x-small" variant="tonal" color="success" prepend-icon="mdi-paperclip">{{ t('immo.bill.costs.doc_ok') }}</v-chip>
                                    </td>
                                    <td class="immo-bill-step__num"><template v-if="it.allocable_share !== null && it.allocable_share !== undefined">{{ formatMoney(it.allocable_share) }}</template></td>
                                    <td class="immo-bill-costs__actions">
                                        <v-btn icon="mdi-pencil-outline" variant="text" size="small" class="immo-bill-touch" :aria-label="t('immo.edit')" :disabled="!can_edit" @click.stop="openDialog(it.cost_item_id)" />
                                        <v-btn icon="mdi-delete-outline" variant="text" size="small" class="immo-bill-touch" :aria-label="t('immo.delete')" :disabled="!can_edit" @click.stop="askDelete(it)" />
                                    </td>
                                </tr>
                            </template>
                        </template>
                    </tbody>
                    <tfoot>
                        <tr>
                            <th>{{ t('immo.bill.costs.sum') }}</th>
                            <th class="immo-bill-step__num">{{ formatMoney(overview?.total ?? sum) }}</th>
                            <th class="immo-bill-step__num">{{ overview?.prior_total ? formatMoney(overview.prior_total) : '' }}</th>
                            <th colspan="3" />
                        </tr>
                    </tfoot>
                </v-table>
            </div>
        </section-card>

        <billing-cost-dialog v-model="dialog_open" :cost_item_id="dialog_id" :preset="dialog_preset" @saved="onSaved" @upload="upload_open = true" />
        <billing-cost-take-dialog v-model="ap_open" mode="ap" @saved="onSaved" />
        <billing-cost-take-dialog v-model="proposal_open" mode="proposal" @saved="onSaved" />
        <immo-upload-dialog v-model="upload_open" @uploaded="onUploaded" />
        <v-dialog v-model="delete_open" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.bill.costs.delete_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="delete_open = false" /></v-card-title>
                <v-card-text>{{ t('immo.bill.costs.delete_text', { title: delete_item?.title || typeName(delete_item?.cost_type_code) }) }}</v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" class="immo-bill-touch" @click="delete_open = false">{{ t('immo.cancel') }}</v-btn><v-btn color="error" variant="flat" class="immo-bill-touch" :loading="work.busy.value === 'delete'" @click="doDelete">{{ t('immo.delete') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import ImmoUploadDialog from '../immo-upload-dialog.vue'
import BillingCostDialog from './billing-cost-dialog.vue'
import BillingCostTakeDialog from './billing-cost-take-dialog.vue'
import { useSettlementWork } from './useSettlementWork.js'
import { catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import './billing-step.css'

const { t } = useI18n()
const work = useSettlementWork()
const can_edit = computed(() => work.editable.value && work.store.can('cost.write'))
const overview = computed(() => work.overview.value)
const typeName = (code) => catLabel('cost_types_immo', code, code)

const missing_types = computed(() => overview.value?.missing_cost_types || [])
const no_doc_ids = computed(() => new Set((work.precheck.value?.items || []).filter(i => i.code === 'COST-ITEM-NO-DOCUMENT').map(i => i.cost_item_id)))

/** Kostenarten: Übersicht (Betrag, Vorjahr) + Berechnung (Schlüssel, umlagefähig) + Positionen; ein Eintrag je Kostenart */
const groups = computed(() => {
    const map = new Map()
    const entry = (code) => { if (!map.has(code)) map.set(code, { code, name: typeName(code), amount: 0, prior: null, change_pct: null, outlier: false, is_new: false, provisional: 0, no_doc: 0, key_text: '', allocable: null, non_allocable: 0, items: [], sort: 9999 }); return map.get(code) }
    ;(overview.value?.rows || []).forEach((r, i) => {
        if (r.missing) return
        const g = entry(r.cost_type_code); g.name = r.cost_type_name ? catLabel('cost_types_immo', r.cost_type_code, r.cost_type_name) : g.name
        Object.assign(g, { amount: r.amount, prior: r.prior_amount, change_pct: r.change_pct, outlier: r.outlier, is_new: r.new, provisional: r.provisional_count, no_doc: r.no_document_count, sort: i })
    })
    work.cost_totals.value.forEach((c) => {
        const g = entry(c.cost_type_code)
        g.key_text = c.key_label_full || c.key_label || c.key_text; g.allocable = c.allocable_total; g.non_allocable = c.non_allocable_total
        if (!(overview.value?.rows || []).length) g.amount = c.gross_total
    })
    work.cost_items.value.forEach((it) => { entry(it.cost_type_code).items.push(it) })
    return [...map.values()].sort((a, b) => a.sort - b.sort || a.name.localeCompare(b.name))
})
const sum = computed(() => groups.value.reduce((s, g) => s + Number(g.amount || 0), 0))

const open = reactive({})
const toggle = (c) => { open[c] = !open[c] }
// neue Kostenarten erscheinen aufgeklappt, damit die Positionen sofort sichtbar sind; Eingeklapptes bleibt bei Aktualisierung so
const seen = new Set()
watch(groups, (gs) => gs.forEach((g) => { if (!seen.has(g.code)) { seen.add(g.code); open[g.code] = true } }), { immediate: true })
const focus_id = ref(null)

const dialog_open = ref(false)
const dialog_id = ref(null)
const dialog_preset = ref({})
const ap_open = ref(false)
const proposal_open = ref(false)
const upload_open = ref(false)
const delete_open = ref(false)
const delete_item = ref(null)

function openDialog(id, preset = {}) { dialog_id.value = id; dialog_preset.value = preset; dialog_open.value = true }
function onSaved() { work.load({ quiet: true }) }
function onUploaded() { toast.success(t('immo.bill.check.uploaded')) }
function askDelete(it) { delete_item.value = it; delete_open.value = true }
async function doDelete() {
    const res = await work.run('delete', 'deleteCostItem', { id: delete_item.value.cost_item_id }, { success: 'immo.bill.costs.deleted' })
    if (res) delete_open.value = false
}

/** Sprung aus der Vollständigkeitsprüfung: Position öffnen oder Kostenart vorbelegen */
function applyFocus() {
    const f = work.focus.value
    if (!f) return
    if (f.cost_item_id) {
        const it = work.cost_items.value.find(x => x.cost_item_id === f.cost_item_id)
        if (it) open[it.cost_type_code] = true
        focus_id.value = f.cost_item_id
    } else if (f.cost_type_code && can_edit.value) {
        openDialog(null, { cost_type_code: f.cost_type_code })
    }
    work.focus.value = null
}
watch(() => work.focus.value, applyFocus)
watch(groups, (gs) => { gs.forEach(g => { if (!(g.code in open) && g.items.length <= 4) open[g.code] = true }) }, { immediate: true })
onMounted(() => { ensureCatalog('cost_types_immo'); applyFocus() })
</script>

<style scoped>
.immo-bill-costs__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap-sm); }
.immo-bill-costs__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-xl); text-align: center; color: var(--oserp-text-muted); }
.immo-bill-costs__table { min-width: 720px; }
.immo-bill-costs__type { cursor: pointer; background: var(--oserp-surface-soft); }
.immo-bill-costs__item td { vertical-align: top; }
.immo-bill-costs__item--focus { outline: 2px solid var(--oserp-primary); outline-offset: -2px; }
.immo-bill-costs__title { font-weight: 500; overflow-wrap: anywhere; }
.immo-bill-costs__prorated { margin-top: var(--oserp-gap-xs); font-size: 0.8125rem; }
.immo-bill-costs__up { color: rgb(var(--v-theme-warning)); font-weight: 600; }
.immo-bill-costs__actions { white-space: nowrap; text-align: end; }
</style>
