<!-- src/features/immo/components/billing/billing-send-dialog.vue -->
<!--
    Versand der Mieterabrechnung: je Mieter ein Anschreiben (Vorlage bk_settlement_cover) als Entwurf anlegen, Vorschau, fehlende Angaben
    ergänzen, Anschreiben und Abrechnung als ein PDF ablegen und senden (immoCommunicationSend), danach den Versand anstoßen (immoDispatchRun).
    Mit mehreren Mietern ("Alle versenden") läuft dasselbe nacheinander; Mieter mit fehlenden Angaben bleiben als Entwurf stehen.
    Im Testbetrieb (Einstellung dispatch_mode = test) geht nichts hinaus; der Bildschirm sagt das deutlich.
    Props: modelValue, rows (Mieterzeilen aus der Abrechnung). Event: done
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="760" scrollable persistent @update:model-value="close">
        <v-card data-bill="send-dialog">
            <v-card-title class="d-flex align-center">{{ single ? t('immo.bill.send.title_one', { name: (rows[0]?.recipient_name || rows[0]?.contract_no || rows[0]?.unit_label) }) : t('immo.bill.send.title_all', { n: rows.length }) }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="close(false)" /></v-card-title>
            <v-card-text>
                <v-alert v-if="test_mode" type="warning" variant="tonal" icon="mdi-test-tube" class="mb-3" data-bill="test-mode">
                    <strong>{{ t('immo.bill.send.test_title') }}</strong>
                    <div class="immo-bill-step__sub">{{ t('immo.bill.send.test_text') }}</div>
                </v-alert>
                <v-progress-linear v-if="busy" indeterminate class="mb-2" />

                <!-- Schritt 1: Vorbereitung und Vorschau -->
                <template v-if="phase === 'prepare'">
                    <p class="immo-bill-step__sub mb-3">{{ t('immo.bill.send.hint') }}</p>
                    <div v-for="it in items" :key="it.row.id" class="immo-bill-send__item" :data-send-tenant="it.row.id">
                        <div class="immo-bill-send__head">
                            <strong>{{ it.row.recipient_name || it.row.contract_no || it.row.unit_label }}</strong>
                            <span class="immo-bill-step__sub">{{ it.row.unit_label }}</span>
                        </div>
                        <v-select v-model="it.channel" :items="channel_items" :label="t('immo.bill.send.channel')" density="compact" hide-details="auto" data-bill="send-channel" :error-messages="it.channel ? [] : [t('immo.bill.send.channel_missing')]" />
                        <div v-if="it.preferred" class="immo-bill-step__sub">{{ t('immo.bill.send.preferred') }}</div>
                        <template v-if="single">
                            <v-progress-linear v-if="it.loading" indeterminate class="mt-2" />
                            <div v-if="it.subject" class="immo-bill-send__preview" data-bill="send-preview">
                                <div class="immo-bill-send__subject">{{ it.subject }}</div>
                                <!-- Vorschau des Anschreibens: Text, kein HTML -->
                                <div class="immo-bill-send__body">{{ it.body_text }}</div>
                            </div>
                            <div v-if="it.unresolved.length" class="mt-2" data-bill="send-unresolved">
                                <v-alert type="warning" variant="tonal" density="compact" class="mb-2">{{ t('immo.bill.send.unresolved') }}</v-alert>
                                <v-text-field v-for="code in it.unresolved" :key="code" v-model="it.fill[code]" :label="placeholderLabel(code)" density="compact" hide-details="auto" data-bill="send-fill" />
                                <v-btn variant="tonal" size="small" class="immo-bill-touch mt-1" data-bill="send-fill-ok" :disabled="!it.unresolved.some(c => (it.fill[c] || '').trim())" @click="applyFill(it)">{{ t('immo.bill.send.apply') }}</v-btn>
                            </div>
                            <div v-if="it.subject" class="mt-2">
                                <v-btn variant="text" size="small" class="immo-bill-touch" prepend-icon="mdi-pencil-outline" data-bill="send-edit" @click="it.edit_open = !it.edit_open">{{ t('immo.bill.send.edit_prefilled') }}</v-btn>
                                <div v-if="it.edit_open" data-bill="send-edit-fields">
                                    <p class="immo-bill-step__sub">{{ t('immo.bill.send.edit_hint') }}</p>
                                    <v-text-field v-for="code in prefilled_codes(it)" :key="code" v-model="it.fill[code]" :label="placeholderLabel(code)" density="compact" hide-details="auto" />
                                    <v-btn variant="tonal" size="small" class="immo-bill-touch mt-1" data-bill="send-edit-ok" :disabled="!prefilled_codes(it).some(c => (it.fill[c] || '').trim())" @click="applyFill(it, true)">{{ t('immo.bill.send.apply') }}</v-btn>
                                </div>
                            </div>
                        </template>
                        <v-alert v-if="it.error" type="error" variant="tonal" density="compact" class="mt-2">{{ it.error }}</v-alert>
                    </div>
                </template>

                <!-- Schritt 2: Ergebnis -->
                <template v-else>
                    <ul class="immo-bill-list" data-bill="send-result">
                        <li v-for="it in items" :key="it.row.id" class="immo-bill-list__item" :data-send-state="it.state">
                            <v-icon :color="stateColor(it.state)" class="immo-bill-list__icon">{{ stateIcon(it.state) }}</v-icon>
                            <div class="immo-bill-list__text">
                                <strong>{{ it.row.recipient_name || it.row.contract_no || it.row.unit_label }}</strong>
                                <div>{{ t(`immo.bill.send.state.${it.state}`) }}</div>
                                <div v-if="it.error" class="immo-bill-step__sub">{{ it.error }}</div>
                                <ul v-if="it.blocking.length" class="immo-bill-send__blocking"><li v-for="(b, i) in it.blocking" :key="i">{{ b }}</li></ul>
                            </div>
                        </li>
                    </ul>
                    <p v-if="any_queued" class="immo-bill-step__sub mt-3">{{ t('immo.bill.send.after_hint') }}</p>
                </template>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" class="immo-bill-touch" :disabled="busy" @click="close(false)">{{ phase === 'prepare' ? t('immo.cancel') : t('immo.close') }}</v-btn>
                <v-btn v-if="phase === 'prepare'" color="primary" variant="flat" class="immo-bill-touch" data-bill="send-go" :loading="busy" :disabled="!can_send" prepend-icon="mdi-send" @click="send">{{ single ? t('immo.bill.send.go') : t('immo.bill.send.go_all', { n: items.length }) }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import axios from 'axios'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { useSettlementWork } from './useSettlementWork.js'
import { catItems, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { immoLabel } from '../../composables/useImmoFormat.js'
import './billing-step.css'

const props = defineProps({ modelValue: Boolean, rows: { type: Array, default: () => [] } })
const emit = defineEmits(['update:modelValue', 'done'])
const { t } = useI18n()
const display = useDisplay()
const work = useSettlementWork()
const store = work.store

const single = computed(() => props.rows.length === 1)
const channel_items = computed(() => catItems('dispatch_channels_immo').filter(c => ['email', 'eletter', 'post_manual'].includes(c.value)))
const items = ref([])
const phase = ref('prepare')
const busy = ref(false)
const test_mode = ref(true)
const can_send = computed(() => !busy.value && items.value.length > 0 && items.value.every(it => it.channel) && (!single.value || (items.value[0].communication_id && !items.value[0].unresolved.length)))
const any_queued = computed(() => items.value.some(it => it.state === 'queued' || it.state === 'sent'))
const placeholderLabel = (code) => immoLabel(`immo.bill.send.placeholder.${code}`, code)
const stateColor = (s) => ({ sent: 'success', queued: 'success', blocked: 'error', error: 'error', skipped: 'warning' }[s] || 'default')
const stateIcon = (s) => ({ sent: 'mdi-check-circle-outline', queued: 'mdi-timer-sand', blocked: 'mdi-hand-back-left', error: 'mdi-alert-circle-outline', skipped: 'mdi-skip-next-circle-outline' }[s] || 'mdi-help-circle-outline')

const blank = (row) => reactive({ row, channel: null, preferred: false, communication_id: null, subject: '', body_text: '', unresolved: [], fill: {}, loading: false, error: '', state: '', blocking: [], edit_open: false })

async function post(action, body) {
    let data
    try { data = (await axios.post('/api/immo/', { action, ...body })).data } catch (e) { data = e?.response?.data }
    return data
}

/** Versandmodus der Firma lesen: im Testbetrieb geht nichts hinaus */
async function loadMode() {
    const d = await post('immoPrintCheck', {})
    test_mode.value = d?.payload?.results?.dispatch_mode !== 'live'
}

/** Bevorzugter Kanal der Person (party_channels_immo), sonst keiner vorbelegt */
async function loadChannels() {
    const ids = items.value.map(it => it.row.party_id).filter(Boolean)
    if (!ids.length) return
    try {
        const res = await store.immoCall('entityList', { entity: 'party_channels_immo', limit: 200, filter: [{ column: 'party_id', op: 'in', value: ids }], columns: ['party_id', 'channel_code', 'is_preferred', 'for_legal_notices'] })
        for (const it of items.value) {
            const mine = (res.rows || []).map(r => r.values).filter(v => v.party_id === it.row.party_id && channel_items.value.some(c => c.value === v.channel_code))
            const pick = mine.find(v => v.is_preferred) || mine[0]
            if (pick) { it.channel = pick.channel_code; it.preferred = true }
        }
    } catch { /* ohne Vorbelegung weiter */ }
}

function entityOf(row) {
    return { settlement_id: work.settlement_id.value, settlement_tenant_id: row.id, contract_id: row.contract_id, party_id: row.party_id, owner_id: work.head.value.owner_id }
}

async function draft(it) {
    it.loading = true; it.error = ''
    try {
        const res = await store.immoCall('immoCommunicationDraft', { template_code: 'bk_settlement_cover', entity: entityOf(it.row) })
        it.communication_id = res.communication_id
        it.subject = res.preview?.subject || ''
        it.body_text = htmlToText(res.preview?.body || '')
        it.unresolved = res.preview?.unresolved || []
    } catch (e) { it.error = store.errorText(e) } finally { it.loading = false }
}

function htmlToText(html) {
    return String(html).replace(/<\/p>/gi, '\n\n').replace(/<br\s*\/?>/gi, '\n').replace(/<[^>]+>/g, '').replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').trim()
}

const EDITABLE = ['sender_signature', 'payment_deadline', 'evidence_inspection_notice', 'block_bank_details']
/** Von der Datenbank vorbelegte, änderbare Angaben (alles, was nicht noch fehlt) */
const prefilled_codes = (it) => EDITABLE.filter(c => !it.unresolved.includes(c))

async function applyFill(it, edit = false) {
    const values = {}
    for (const c of (edit ? prefilled_codes(it) : it.unresolved)) if ((it.fill[c] || '').trim()) values[c] = it.fill[c].trim()
    it.error = ''
    try {
        const res = await store.immoCall('immoCommunicationUpdate', { communication_id: it.communication_id, values })
        const g = await store.immoCall('immoCommunicationGet', { communication_id: it.communication_id })
        it.subject = g.communication?.subject || it.subject
        it.body_text = htmlToText(g.communication?.body_html || g.communication?.body || '')
        it.unresolved = res.unresolved || g.unresolved || []
    } catch (e) { it.error = store.errorText(e) }
}

async function open() {
    phase.value = 'prepare'; busy.value = false
    items.value = props.rows.map(blank)
    await Promise.all([ensureCatalog('dispatch_channels_immo'), loadMode()])
    await loadChannels()
    if (single.value) await draft(items.value[0])
}

/** Ein Mieter: Entwurf (falls noch keiner), PDF aus Anschreiben und Abrechnung ablegen, senden */
async function sendOne(it) {
    it.error = ''; it.blocking = []
    if (!it.communication_id) await draft(it)
    if (!it.communication_id) { it.state = 'error'; return }
    if (it.unresolved.length) { it.state = 'skipped'; it.error = t('immo.bill.send.unresolved'); return }
    const p = await post('immoPrintLetter', { communication_id: it.communication_id, store: true, append_settlement_tenant_id: it.row.id })
    if (!p?.success) { it.state = 'error'; it.error = store.errorText({ code: p?.text, params: p?.payload?.params, message: p?.payload?.message }); return }
    try {
        const res = await store.immoCall('immoCommunicationSend', { communication_id: it.communication_id, channel_code: it.channel })
        if (res.blocked) { it.state = 'blocked'; it.blocking = (res.blocking || []).map(b => b.message || b.rule_name || b.text || '').filter(Boolean); return }
        it.dispatch_id = res.dispatch_id
        it.state = res.sent ? 'sent' : 'queued'
    } catch (e) { it.state = 'error'; it.error = store.errorText(e) }
}

async function send() {
    busy.value = true
    try {
        for (const it of items.value) await sendOne(it)
        // Versand jetzt anstoßen (E-Mail, E-Brief, Selbstdruck); im Testbetrieb entstehen nur Dateien im Testordner
        if (items.value.some(it => it.state === 'queued')) await post('immoDispatchRun', { limit: 50 })
        phase.value = 'result'
        await work.load({ quiet: true })
        emit('done')
    } finally { busy.value = false }
}

function close(v) { if (busy.value) return; emit('update:modelValue', false) }
watch(() => props.modelValue, (v) => { if (v) open() })
</script>

<style scoped>
.immo-bill-send__item { border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); padding: var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.immo-bill-send__head { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); align-items: baseline; margin-bottom: var(--oserp-gap-sm); }
.immo-bill-send__preview { margin-top: var(--oserp-gap-sm); padding: var(--oserp-gap-sm); background: var(--oserp-surface-soft); border-radius: var(--oserp-radius-sm); max-height: 260px; overflow: auto; }
.immo-bill-send__subject { font-weight: 600; margin-bottom: var(--oserp-gap-xs); }
.immo-bill-send__body { white-space: pre-wrap; overflow-wrap: anywhere; font-size: 0.9375rem; }
.immo-bill-send__blocking { margin: var(--oserp-gap-xs) 0 0; padding-inline-start: 1.25rem; font-size: 0.875rem; }
</style>
