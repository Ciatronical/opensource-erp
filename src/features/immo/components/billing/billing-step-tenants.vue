<!-- src/features/immo/components/billing/billing-step-tenants.vue -->
<!--
    Schritt 7 – Mieterabrechnungen: je Mieter das Mieterblatt am Bildschirm (getSettlementSheet), PDF-Vorschau und Ablegen (Druckdienst),
    Zustellung erfassen (recordSettlementDelivery bzw. bei importierten Abrechnungen immoSettlementImportDelivery), Fristen (getSettlementDeadlines,
    Verspätung nicht zu vertreten), Einwendungen und Belegeinsicht (getSettlementEvidence). Ein Versand aus dem Programm gibt es hier nicht:
    das PDF wird abgelegt und die Zustellung vermerkt.
-->
<template>
    <div>
        <section-card :title="t('immo.bill.ten.title')" icon="mdi-account-details-outline">
            <p class="immo-bill-step__intro">{{ t('immo.bill.ten.intro') }}</p>
            <v-alert v-if="!work.locked.value" type="info" variant="tonal" density="compact" class="mb-3" data-bill="not-final">
                {{ t('immo.bill.ten.not_final') }} <a href="#" @click.prevent="work.goStep('finalize')">{{ t('immo.bill.steps.finalize') }}</a>
            </v-alert>
            <div v-if="work.locked.value && work.tenants.value.length" class="immo-bill-step__bar">
                <v-btn color="primary" variant="flat" prepend-icon="mdi-send-variant-outline" class="immo-bill-touch" data-bill="send-all" :disabled="!unsent.length || !work.store.can('settlement.send')" @click="openSend(unsent)">{{ t('immo.bill.send.all', { n: unsent.length }) }}</v-btn>
            </div>
            <v-progress-linear v-if="loading" indeterminate />
            <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mb-3">{{ error }}</v-alert>
            <v-alert v-if="!work.tenants.value.length" type="info" variant="tonal">{{ t('immo.bill.prepay.no_tenants') }}</v-alert>

            <article v-for="r in work.tenants.value" :key="r.id" class="immo-bill-ten" :data-tenant="r.id">
                <header class="immo-bill-ten__head">
                    <div class="immo-bill-ten__name">
                        <strong>{{ r.recipient_name || r.contract_no || r.unit_label }}</strong>
                        <div class="immo-bill-step__sub">{{ r.unit_label }} · {{ formatDate(r.use_from) }} – {{ formatDate(r.use_to) }}</div>
                    </div>
                    <div class="immo-bill-ten__bal">
                        <v-chip :color="r.balance > 0 ? 'warning' : 'success'" variant="tonal" size="small">{{ r.balance > 0 ? t('immo.bill.result.additional') : t('immo.bill.result.credit') }}</v-chip>
                        <strong>{{ formatMoney(Math.abs(r.balance)) }}</strong>
                    </div>
                </header>
                <div class="immo-bill-ten__state">
                    <billing-ampel v-if="dl[r.id]" :ampel="ampelOf(dl[r.id])" :days_left="dl[r.id].days_left" />
                    <span v-if="r.delivered_on" class="immo-bill-step__sub"><v-icon size="small" color="success">mdi-check</v-icon> {{ t('immo.bill.ten.delivered', { date: formatDate(r.delivered_on) }) }}</span>
                    <span v-else-if="r.sent_on" class="immo-bill-step__sub">{{ t('immo.bill.ten.sent', { date: formatDate(r.sent_on) }) }}</span>
                    <span v-else class="immo-bill-step__sub">{{ t('immo.bill.ten.not_sent') }}</span>
                    <v-chip v-for="d in (disp[r.id] || []).slice(0, 1)" :key="d.key" size="x-small" variant="tonal" :color="d.status_code === 'queued' ? 'info' : 'success'" prepend-icon="mdi-send-variant-outline" :data-dispatch="d.status_code">{{ dispatchText(d) }}</v-chip>
                    <v-chip v-if="r.claim_capped" size="x-small" color="warning" variant="tonal" prepend-icon="mdi-content-cut">{{ t('immo.bill.result.capped') }}</v-chip>
                    <v-chip v-if="dl[r.id]?.open_objections" size="x-small" color="error" variant="tonal" prepend-icon="mdi-message-alert-outline">{{ t('immo.bill.ten.open_objections', { n: dl[r.id].open_objections }) }}</v-chip>
                    <span v-if="r.objection_until" class="immo-bill-step__sub">{{ t('immo.bill.ten.objection_until', { date: formatDate(r.objection_until) }) }}</span>
                </div>
                <div class="immo-bill-ten__acts">
                    <v-btn variant="tonal" size="small" :prepend-icon="open[r.id] ? 'mdi-chevron-up' : 'mdi-file-document-outline'" class="immo-bill-touch" data-bill="sheet" :loading="sheet_busy === r.id" @click="toggleSheet(r)">{{ t('immo.bill.ten.sheet') }}</v-btn>
                    <v-btn variant="tonal" size="small" prepend-icon="mdi-file-pdf-box" class="immo-bill-touch" data-bill="pdf" :loading="pdf_busy === r.id" @click="showPdf(r)">{{ t('immo.bill.ten.pdf') }}</v-btn>
                    <v-btn variant="tonal" size="small" prepend-icon="mdi-content-save-outline" class="immo-bill-touch" data-bill="store" :disabled="!work.locked.value || !work.store.can('settlement.send')" :loading="store_busy === r.id" @click="storePdf(r)">{{ t('immo.bill.ten.store') }}</v-btn>
                    <v-btn color="primary" variant="flat" prepend-icon="mdi-send-variant-outline" class="immo-bill-touch" data-bill="send" :disabled="!work.locked.value || !work.store.can('settlement.send')" @click="openSend([r])">{{ t('immo.bill.send.one') }}</v-btn>
                    <v-btn variant="tonal" size="small" prepend-icon="mdi-email-check-outline" class="immo-bill-touch" data-bill="delivery" :disabled="!work.locked.value || !work.store.can('settlement.send')" @click="openDelivery(r)">{{ r.delivered_on ? t('immo.bill.ten.delivery_again') : t('immo.bill.ten.delivery') }}</v-btn>
                    <v-btn variant="text" size="small" prepend-icon="mdi-message-alert-outline" class="immo-bill-touch" data-bill="objection" :disabled="!work.locked.value || !work.store.can('settlement.send')" @click="openObjection(r)">{{ t('immo.bill.ten.objection') }}</v-btn>
                    <v-btn v-if="dl[r.id] && dl[r.id].can_excuse" variant="text" size="small" prepend-icon="mdi-shield-check-outline" class="immo-bill-touch" data-bill="excuse" :disabled="!work.store.can('settlement.finalize')" @click="openExcuse(r)">{{ t('immo.bill.ten.excuse') }}</v-btn>
                    <span v-if="dl[r.id] && !dl[r.id].can_excuse && dl[r.id].excuse_reason && !['not_capped', 'already_excused'].includes(dl[r.id].excuse_reason.code)" class="immo-bill-step__sub" data-bill="excuse-hint">{{ dl[r.id].excuse_reason.text }}</span>
                    <v-chip v-if="dl[r.id]?.excused" size="small" color="info" variant="tonal" prepend-icon="mdi-shield-check-outline">{{ t('immo.bill.ten.excused') }}</v-chip>
                </div>

                <div v-if="open[r.id] && sheets[r.id]" class="immo-bill-sheet" data-bill="sheet-body">
                    <div class="immo-bill-sheet__grid">
                        <div><span class="immo-bill-step__sub">{{ t('immo.bill.sum.costs') }}</span><strong>{{ formatMoney(sheets[r.id].result.total_costs) }}</strong></div>
                        <div><span class="immo-bill-step__sub">{{ t('immo.bill.sum.prepaid') }}</span><strong>{{ formatMoney(sheets[r.id].result.prepay_used) }}</strong></div>
                        <div><span class="immo-bill-step__sub">{{ sheets[r.id].result.is_credit ? t('immo.bill.result.credit') : t('immo.bill.result.additional') }}</span><strong>{{ formatMoney(Math.abs(sheets[r.id].result.balance)) }}</strong></div>
                    </div>
                    <div class="immo-bill-step__scroll">
                        <v-table density="compact">
                            <thead><tr><th>{{ t('immo.bill.costs.type') }}</th><th class="text-end">{{ t('immo.bill.ten.total') }}</th><th class="text-end">{{ t('immo.bill.ten.share') }}</th></tr></thead>
                            <tbody>
                                <tr v-for="c in sheets[r.id].cost_types" :key="c.cost_type_code">
                                    <td>{{ c.cost_type_label }}<div class="immo-bill-step__sub">{{ c.key_label_full || c.lines?.[0]?.key_label || c.key_text }}</div></td>
                                    <td class="immo-bill-step__num">{{ formatMoney(c.total_cost) }}</td>
                                    <td class="immo-bill-step__num"><strong>{{ formatMoney(c.amount) }}</strong></td>
                                </tr>
                            </tbody>
                        </v-table>
                    </div>
                    <div v-if="sheets[r.id].heating?.length" class="immo-bill-step__sub mt-2"><v-icon size="small" color="info">mdi-radiator</v-icon> {{ t('immo.bill.ten.heating', { n: sheets[r.id].heating.length }) }}</div>
                    <div v-if="sheets[r.id].co2?.applicable" class="immo-bill-step__sub"><v-icon size="small" color="info">mdi-molecule-co2</v-icon> {{ t('immo.bill.lines.co2', { tenant: formatMoney(sheets[r.id].co2.tenant_amount), landlord: formatMoney(sheets[r.id].co2.landlord_amount) }) }}</div>
                    <ul class="immo-bill-sheet__notices">
                        <li v-for="n in sheets[r.id].notices" :key="n.code">{{ n.text }} <span class="immo-bill-step__sub">{{ n.legal_ref }}</span></li>
                    </ul>
                    <ul v-if="sheets[r.id].form_check?.missing?.length" class="immo-bill-sheet__notices">
                        <li v-for="m in sheets[r.id].form_check.missing" :key="m.code"><v-icon size="small" :color="SEVERITY_COLOR[m.severity]">{{ SEVERITY_ICON[m.severity] }}</v-icon> {{ m.missing_text || m.message }}</li>
                    </ul>
                </div>
            </article>
        </section-card>

        <section-card v-if="work.objections.value.length" :title="t('immo.bill.obj.title')" icon="mdi-message-alert-outline" class="mt-4">
            <ul class="immo-bill-list">
                <li v-for="o in work.objections.value" :key="o.id" class="immo-bill-list__item" :data-objection="o.id">
                    <div class="immo-bill-list__text">
                        <strong>{{ tenantName(o.settlement_tenant_id) }}</strong> · {{ formatDate(o.received_on) }}
                        <div>{{ o.summary }}</div>
                        <div v-if="o.extra?.in_time === false" class="immo-bill-step__sub"><v-icon size="small" color="warning">mdi-clock-alert-outline</v-icon> {{ t('immo.bill.obj.late') }}</div>
                    </div>
                    <v-select data-bill="obj-status" :model-value="o.status_code" :items="obj_status_items" density="compact" hide-details variant="outlined" class="immo-bill-obj__status" :disabled="!work.store.can('settlement.send')" :aria-label="t('immo.bill.obj.status')" @update:model-value="v => setObjStatus(o, v)" />
                </li>
            </ul>
        </section-card>

        <section-card v-if="evidence" :title="t('immo.bill.ev.title')" icon="mdi-folder-search-outline" class="mt-4">
            <p class="immo-bill-step__intro">{{ t('immo.bill.ev.intro', { ref: evidence.inspection_legal_ref || '' }) }}</p>
            <v-alert v-if="evidence.missing?.length" type="warning" variant="tonal" density="compact" class="mb-3">{{ t('immo.bill.ev.missing', { n: evidence.missing.length }) }}</v-alert>
            <div v-for="c in evidence.cost_types || []" :key="c.cost_type_code" class="immo-bill-ev__group">
                <strong>{{ c.cost_type_label }}</strong> <span class="immo-bill-step__sub">{{ formatMoney(c.total_cost) }}</span>
                <ul class="immo-bill-list">
                    <li v-for="(i, k) in c.items" :key="k" class="immo-bill-list__item">
                        <div class="immo-bill-list__text">{{ i.title }}<span v-if="i.vendor" class="immo-bill-step__sub"> · {{ i.vendor }}</span></div>
                        <v-chip size="x-small" :color="i.documents?.length ? 'success' : 'warning'" variant="tonal">{{ i.documents?.length ? t('immo.bill.ev.with_doc', { n: i.documents.length }) : t('immo.bill.ev.no_doc') }}</v-chip>
                    </li>
                </ul>
            </div>
        </section-card>

        <!-- PDF-Vorschau -->
        <v-dialog v-model="pdf_open" :fullscreen="display.smAndDown.value" max-width="960">
            <v-card data-bill="pdf-dialog">
                <v-card-title class="d-flex align-center">{{ t('immo.bill.ten.pdf_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="pdf_open = false" /></v-card-title>
                <v-card-text>
                    <v-alert v-if="pdf_error" type="error" variant="tonal" density="compact">{{ pdf_error }}</v-alert>
                    <template v-else-if="pdf_url">
                        <v-alert v-if="pdf_info?.unresolved?.length" type="warning" variant="tonal" density="compact" class="mb-2">{{ t('immo.bill.ten.pdf_unresolved', { n: pdf_info.unresolved.length }) }}</v-alert>
                        <div class="immo-bill-step__sub mb-1" data-bill="pdf-info">{{ t('immo.bill.ten.pdf_pages', { n: pdf_info?.pages || 0 }) }}</div>
                        <iframe :src="pdf_url" class="immo-bill-pdf" :title="t('immo.bill.ten.pdf_title')" />
                    </template>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn v-if="pdf_url" variant="tonal" prepend-icon="mdi-open-in-new" class="immo-bill-touch" :href="pdf_url" target="_blank" rel="noopener">{{ t('immo.bill.ten.pdf_open') }}</v-btn>
                    <v-btn variant="text" class="immo-bill-touch" @click="pdf_open = false">{{ t('immo.close') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <billing-send-dialog v-model="send_open" :rows="send_rows" @done="loadExtras" />

        <!-- Zustellung erfassen -->
        <v-dialog v-model="del_open" :fullscreen="display.smAndDown.value" max-width="560">
            <v-card data-bill="delivery-dialog">
                <v-card-title class="d-flex align-center">{{ t('immo.bill.del.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="del_open = false" /></v-card-title>
                <v-card-text>
                    <p class="immo-bill-step__sub mb-3">{{ del_row?.recipient_name || del_row?.contract_no || del_row?.unit_label }} · {{ t('immo.bill.del.hint') }}</p>
                    <v-select v-if="!work.head.value?.is_imported" v-model="del.channel_code" :items="channel_items" :label="t('immo.bill.del.channel')" data-bill="del-channel" />
                    <v-select v-if="!work.head.value?.is_imported" v-model="del.proof_code" :items="proof_items" :label="t('immo.bill.del.proof')" clearable />
                    <v-text-field v-if="!work.head.value?.is_imported" v-model="del.sent_on" type="date" :label="t('immo.bill.del.sent_on')" data-bill="del-sent" />
                    <v-text-field v-model="del.delivered_on" type="date" :label="t('immo.bill.del.delivered_on')" :hint="t('immo.bill.del.delivered_hint')" persistent-hint data-bill="del-delivered" />
                    <v-alert v-if="del_error" type="error" variant="tonal" density="compact" class="mt-3">{{ del_error }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" class="immo-bill-touch" @click="del_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" class="immo-bill-touch" data-bill="delivery-ok" :loading="work.busy.value === 'delivery'" @click="doDelivery">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Einwendung erfassen -->
        <v-dialog v-model="obj_open" :fullscreen="display.smAndDown.value" max-width="560">
            <v-card data-bill="objection-dialog">
                <v-card-title class="d-flex align-center">{{ t('immo.bill.obj.new_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="obj_open = false" /></v-card-title>
                <v-card-text>
                    <p class="immo-bill-step__sub mb-3">{{ obj_row?.recipient_name || obj_row?.contract_no || obj_row?.unit_label }}</p>
                    <v-text-field v-model="obj.received_on" type="date" :label="t('immo.bill.obj.received_on')" />
                    <v-select v-model="obj.channel_code" :items="channel_items" :label="t('immo.bill.del.channel')" clearable />
                    <v-textarea v-model="obj.summary" :label="t('immo.bill.obj.summary')" rows="3" auto-grow data-bill="obj-summary" />
                    <v-alert v-if="obj_error" type="error" variant="tonal" density="compact">{{ obj_error }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" class="immo-bill-touch" @click="obj_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" class="immo-bill-touch" data-bill="objection-ok" :loading="work.busy.value === 'objection'" :disabled="!obj.summary.trim()" @click="doObjection">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <billing-reason-dialog v-model="exc_open" :title="t('immo.bill.ten.excuse_title')" :text="t('immo.bill.ten.excuse_text')" :confirm="t('immo.bill.ten.excuse')" :busy="work.busy.value === 'excuse'" :error="exc_error" :required="true" @confirm="doExcuse" />
    </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import axios from 'axios'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import BillingAmpel from './billing-ampel.vue'
import BillingReasonDialog from './billing-reason-dialog.vue'
import BillingSendDialog from './billing-send-dialog.vue'
import { useSettlementWork } from './useSettlementWork.js'
import { ImmoError } from '../../stores/immo.store.js'
import { SEVERITY_COLOR, SEVERITY_ICON, lightToAmpel, optional } from './billing.lib.js'
import { catItems, catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import './billing-step.css'

const { t } = useI18n()
const display = useDisplay()
const work = useSettlementWork()

const loading = ref(false)
const error = ref('')
const dl = ref({})              // settlement_tenant_id -> Fristzeile (getSettlementDeadlines)
const evidence = ref(null)
const sheets = ref({})
const open = reactive({})
const ampelOf = (row) => lightToAmpel(row.delivered_on ? 'done' : row.light)

const channel_items = computed(() => catItems('dispatch_channels_immo'))
const proof_items = computed(() => catItems('delivery_proof_types_immo'))
const obj_status_items = computed(() => catItems('objection_statuses_immo'))
const tenantName = (id) => work.tenants_all.value.find(r => r.id === id)?.recipient_name || ''

/** Fristen und Belegeinsicht in einem Batch; fehlt eine Funktion (ältere Datenbank), bleibt der Teil leer */
async function loadExtras() {
    loading.value = true; error.value = ''
    try {
        const id = work.settlement_id.value
        const [d, e] = await Promise.all([optional('getSettlementDeadlines', { settlement_id: id }), optional('getSettlementEvidence', { settlement_id: id })])
        dl.value = Object.fromEntries((d.data?.rows || []).map(r => [r.settlement_tenant_id, r]))
        evidence.value = e.data
        await loadDispatches()
    } catch (e) { error.value = work.store.errorText(e) } finally { loading.value = false }
}

// Versand (Anschreiben mit Abrechnung)
const send_open = ref(false)
const send_rows = ref([])
const disp = ref({})            // settlement_tenant_id -> Versandzeilen (neueste zuerst)
const unsent = computed(() => work.tenants.value.filter(r => !r.delivered_on && !(disp.value[r.id] || []).length))
function openSend(rows) { send_rows.value = rows; send_open.value = true }
const dispatchText = (d) => (d.status_code === 'queued' && d.provider_status === 'testversand') ? t('immo.bill.send.disp_test', { channel: catLabel('dispatch_channels_immo', d.channel_code, d.channel_code) }) : t('immo.bill.send.disp_state', { state: d.status_code, channel: catLabel('dispatch_channels_immo', d.channel_code, d.channel_code) })
async function loadDispatches() {
    const ids = work.tenants.value.map(r => r.id)
    if (!ids.length) return
    try {
        const res = await work.store.immoCall('entityList', { entity: 'dispatches_immo', limit: 300, filter: [{ column: 'settlement_tenant_id', op: 'in', value: ids }], sort: [{ column: 'id', dir: 'desc' }], columns: ['settlement_tenant_id', 'status_code', 'channel_code', 'provider_status'] })
        const m = {}
        for (const r of res.rows || []) (m[r.values.settlement_tenant_id] ||= []).push({ key: r.key, ...r.values })
        disp.value = m
    } catch { disp.value = {} }
}

const sheet_busy = ref(0)
async function toggleSheet(r) {
    if (open[r.id]) { open[r.id] = false; return }
    sheet_busy.value = r.id
    try {
        const res = await work.store.immoCall('getSettlementSheet', { settlement_id: work.settlement_id.value, settlement_tenant_id: r.id })
        sheets.value = { ...sheets.value, [r.id]: res.sheet }
        open[r.id] = true
    } catch (e) { work.store.showError(e) } finally { sheet_busy.value = 0 }
}

// PDF-Vorschau (Druckdienst: eigene Aktion der Schnittstelle, kein immoCall)
const pdf_open = ref(false)
const pdf_busy = ref(0)
const pdf_url = ref('')
const pdf_info = ref(null)
const pdf_error = ref('')
function freeUrl() { if (pdf_url.value) URL.revokeObjectURL(pdf_url.value); pdf_url.value = '' }
async function printAction(action, body) {
    let data
    try { data = (await axios.post('/api/immo/', { action, ...body })).data } catch (e) { data = e?.response?.data }
    if (!data?.success) throw new ImmoError(data?.text || 'IMMO_INTERNAL', data?.payload?.message || '', data?.payload?.params || {})
    return data.payload?.results || {}
}
async function showPdf(r) {
    pdf_busy.value = r.id; pdf_error.value = ''; freeUrl(); pdf_info.value = null
    try {
        const res = await printAction('immoPrintPreview', { settlement_tenant_id: r.id, as: 'json' })
        const bin = atob(res.pdf_base64)
        const bytes = Uint8Array.from(bin, c => c.charCodeAt(0))
        pdf_url.value = URL.createObjectURL(new Blob([bytes], { type: 'application/pdf' }))
        pdf_info.value = res
        pdf_open.value = true
    } catch (e) { pdf_error.value = work.store.errorText(e); pdf_open.value = true } finally { pdf_busy.value = 0 }
}
const store_busy = ref(0)
async function storePdf(r) {
    store_busy.value = r.id
    try {
        const res = await printAction('immoPrint', { kind: 'settlement', id: r.id, store: true })
        toast.success(t(res.duplicate ? 'immo.bill.ten.stored_dup' : 'immo.bill.ten.stored'))
    } catch (e) { work.store.showError(e) } finally { store_busy.value = 0 }
}
onBeforeUnmount(freeUrl)

// Zustellung
const del_open = ref(false)
const del_row = ref(null)
const del_error = ref('')
const del = reactive({ channel_code: null, proof_code: null, sent_on: '', delivered_on: '' })
const today = () => new Date().toISOString().slice(0, 10)
function openDelivery(r) {
    del_row.value = r; del_error.value = ''
    Object.assign(del, { channel_code: r.channel_code || null, proof_code: null, sent_on: r.sent_on || today(), delivered_on: r.delivered_on || '' })
    del_open.value = true
}
async function doDelivery() {
    del_error.value = ''
    const imported = !!work.head.value?.is_imported
    const payload = { settlement_tenant_id: del_row.value.id, delivered_on: del.delivered_on || null }
    if (!imported) payload.sent_on = del.sent_on || null
    if (!imported) Object.assign(payload, { channel_code: del.channel_code || null, proof_code: del.proof_code || null })
    try {
        await work.run('delivery', imported ? 'immoSettlementImportDelivery' : 'recordSettlementDelivery', payload, { success: 'immo.bill.del.done', throwError: true })
        del_open.value = false
        await loadExtras()
    } catch (e) { del_error.value = work.store.errorText(e) }
}

// Einwendung
const obj_open = ref(false)
const obj_row = ref(null)
const obj_error = ref('')
const obj = reactive({ received_on: '', channel_code: null, summary: '' })
function openObjection(r) { obj_row.value = r; obj_error.value = ''; Object.assign(obj, { received_on: today(), channel_code: null, summary: '' }); obj_open.value = true }
async function doObjection() {
    obj_error.value = ''
    try {
        await work.run('objection', 'saveSettlementObjection', { settlement_tenant_id: obj_row.value.id, received_on: obj.received_on || null, channel_code: obj.channel_code || null, summary: obj.summary.trim() }, { success: 'immo.bill.obj.saved', throwError: true })
        obj_open.value = false
        await loadExtras()
    } catch (e) { obj_error.value = work.store.errorText(e) }
}
async function setObjStatus(o, status_code) {
    if (status_code === o.status_code) return
    await work.run('objection_status', 'setSettlementObjectionStatus', { objection_id: o.id, status_code }, { success: 'immo.bill.obj.status_saved' })
    await loadExtras()
}

// Verspätung nicht zu vertreten
const exc_open = ref(false)
const exc_row = ref(null)
const exc_error = ref('')
function openExcuse(r) { exc_row.value = r; exc_error.value = ''; exc_open.value = true }
async function doExcuse(reason) {
    exc_error.value = ''
    try {
        await work.run('excuse', 'excuseSettlementDeadline', { settlement_tenant_id: exc_row.value.id, reason }, { success: 'immo.bill.ten.excused_ok', throwError: true })
        exc_open.value = false
        await loadExtras()
    } catch (e) { exc_error.value = work.store.errorText(e) }
}

watch(() => [work.head.value?.status_code, work.head.value?.calculated_at], loadExtras)
onMounted(() => { ['dispatch_channels_immo', 'delivery_proof_types_immo', 'objection_statuses_immo'].forEach(ensureCatalog); loadExtras() })
</script>

<style scoped>
.immo-bill-ten { border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); padding: var(--oserp-gap); margin-bottom: var(--oserp-gap); background: var(--oserp-surface); }
.immo-bill-ten__head { display: flex; flex-wrap: wrap; justify-content: space-between; gap: var(--oserp-gap); }
.immo-bill-ten__name { min-width: 0; overflow-wrap: anywhere; }
.immo-bill-ten__bal { display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.immo-bill-ten__state { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); margin: var(--oserp-gap-sm) 0; }
.immo-bill-ten__acts { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
.immo-bill-sheet { margin-top: var(--oserp-gap); padding-top: var(--oserp-gap); border-top: 1px dashed var(--oserp-border-soft); }
.immo-bill-sheet__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(140px, 1fr)); gap: var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.immo-bill-sheet__grid > div { display: flex; flex-direction: column; }
.immo-bill-sheet__notices { margin: var(--oserp-gap-sm) 0 0; padding: 0; list-style: none; font-size: 0.875rem; display: flex; flex-direction: column; gap: var(--oserp-gap-xs); }
.immo-bill-obj__status { max-width: 220px; min-width: 160px; }
.immo-bill-ev__group { margin-bottom: var(--oserp-gap); }
.immo-bill-pdf { width: 100%; height: 70vh; border: 1px solid var(--oserp-border-soft); }
</style>
