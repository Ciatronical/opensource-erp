<!-- src/features/immo/views/contracts/immo.rent-increase.vue -->
<!--
    Vorgang „Mieterhöhung“: Zahlen, Fristen (Zugang, Wirksamkeit, Zustimmung, Klage, Sonderkündigungsrecht), Empfänger mit Zustimmung /
    Teilzustimmung / Ablehnung, Versand, Wirksamwerden (Übernahme in den Vertrag), Zurückziehen und Rechtsprüfung.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="head_title" :subtitle="head_subtitle" :back-to="back_to">
            <v-chip v-if="rec" size="small" variant="tonal" :color="status_color">{{ catLabel('increase_statuses_immo', v.status_code) }}</v-chip>
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
                <v-btn v-if="rec" variant="tonal" size="small" prepend-icon="mdi-scale-balance" @click="check_open = true">{{ t('immo.contracts.akte.check') }}</v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="loading && !rec" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">{{ store.errorText(error) }}<template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template></v-alert>

        <div v-else-if="rec" class="immo-rd__stack">
            <v-alert :type="next.type" variant="tonal" density="compact" class="immo-rd__next" :icon="next.icon">
                <strong>{{ t('immo.contracts.akte.next') }}</strong> {{ next.text }}
                <template v-if="next.action" #append><v-btn variant="flat" color="primary" :loading="busy === next.action" @click="do_action(next.action)">{{ t(`immo.contracts.rd.act_${next.action}`) }}</v-btn></template>
            </v-alert>
            <v-alert v-if="action_error" type="error" variant="tonal" density="compact" class="immo-rd__next">{{ action_error }}</v-alert>

            <div class="immo-rd__cards">
                <div class="immo-rd__card"><span>{{ t('immo.contracts.inc.old') }}</span><strong>{{ formatMoney(v.old_amount) }}</strong><small>{{ v.old_per_m2 ? formatMoney(v.old_per_m2) + '/m²' : '' }}</small></div>
                <div class="immo-rd__card immo-rd__card--main"><span>{{ v.approved_amount ? t('immo.contracts.rd.approved') : t('immo.contracts.inc.new') }}</span><strong>{{ formatMoney(v.approved_amount ?? v.requested_amount) }}</strong><small>+{{ formatMoney(v.increase_amount) }} · {{ formatPercent(v.increase_pct) }}</small></div>
                <div class="immo-rd__card"><span>{{ t('immo.contracts.inc.from') }}</span><strong>{{ formatDate(v.effective_from) }}</strong><small>{{ catLabel('limit_reasons_immo', v.limit_reason_code, '') }}</small></div>
            </div>

            <section-card :title="t('immo.contracts.rd.deadlines')" icon="mdi-calendar-clock">
                <dl class="immo-rd__kv">
                    <dt>{{ t('immo.contracts.rd.dispatched') }}</dt><dd>{{ v.dispatched_on ? formatDate(v.dispatched_on) : '–' }}</dd>
                    <dt>{{ t('immo.contracts.rd.received') }}</dt><dd>{{ v.received_on ? formatDate(v.received_on) : t('immo.contracts.rd.received_open') }}</dd>
                    <dt>{{ t('immo.contracts.wiz_inc.consent_until') }}</dt><dd>{{ v.consent_deadline ? formatDate(v.consent_deadline) : '–' }}<v-chip v-if="deadline_chip(v.consent_deadline)" size="x-small" variant="tonal" class="immo-rd__chip">{{ deadline_chip(v.consent_deadline) }}</v-chip></dd>
                    <dt>{{ t('immo.contracts.wiz_inc.suit_until') }}</dt><dd>{{ v.suit_deadline ? formatDate(v.suit_deadline) : '–' }}</dd>
                    <dt>{{ t('immo.contracts.rd.special') }}</dt><dd>{{ v.special_termination_until ? t('immo.contracts.rd.special_text', { until: formatDate(v.special_termination_until), end: formatDate(v.special_termination_end) }) : '–' }}</dd>
                </dl>
                <p class="immo-rd__hint">{{ t('immo.contracts.rd.deadline_hint') }}</p>
            </section-card>

            <section-card :title="t('immo.contracts.rd.consent')" icon="mdi-account-check-outline">
                <v-table density="comfortable">
                    <thead><tr><th>{{ t('immo.contracts.wiz_inc.recipient') }}</th><th>{{ t('immo.contracts.rd.status') }}</th><th class="immo-rd__num">{{ t('immo.contracts.rd.amount') }}</th><th /></tr></thead>
                    <tbody>
                        <tr v-for="r in recipients" :key="r.key">
                            <td>{{ r.labels.party_id }}<div class="immo-rd__muted">{{ r.values.received_on ? t('immo.contracts.rd.rec_on', { date: formatDate(r.values.received_on) }) : '' }}</div></td>
                            <td><v-chip size="small" variant="tonal" :color="r.values.consent_status_code === 'given' ? 'success' : (r.values.consent_status_code === 'refused' ? 'error' : undefined)">{{ r.labels.consent_status_code }}</v-chip></td>
                            <td class="immo-rd__num">{{ r.values.consent_amount ? formatMoney(r.values.consent_amount) : '' }}</td>
                            <td class="immo-rd__act"><v-btn v-if="can_consent" size="small" variant="tonal" prepend-icon="mdi-pencil-outline" @click="open_consent(r)">{{ t('immo.contracts.rd.record') }}</v-btn></td>
                        </tr>
                    </tbody>
                </v-table>
                <p class="immo-rd__hint">{{ t('immo.contracts.rd.consent_hint') }}</p>
            </section-card>

            <section-card :title="t('immo.contracts.rd.basis')" icon="mdi-text-box-check-outline">
                <dl class="immo-rd__kv">
                    <dt>{{ t('immo.contracts.wiz_inc.means') }}</dt><dd>{{ v.justification_means_code ? catLabel('justification_means_immo', v.justification_means_code) : '–' }}</dd>
                    <dt>{{ t('immo.contracts.wiz_inc.ref') }}</dt><dd>{{ v.justification_ref || '–' }}</dd>
                    <dt>{{ t('immo.contracts.wiz_inc.cap') }}</dt><dd>{{ v.cap_max_rent ? formatMoney(v.cap_max_rent) : '–' }}<span v-if="v.cap_pct" class="immo-rd__muted"> ({{ formatPercent(v.cap_pct) }})</span></dd>
                    <dt>{{ t('immo.contracts.inc.comparative') }}</dt><dd>{{ v.comparative_max_rent ? formatMoney(v.comparative_max_rent) : '–' }}</dd>
                </dl>
                <div v-if="comparables.length"><strong>{{ t('immo.contracts.rd.comparables') }}</strong>
                    <ul><li v-for="c in comparables" :key="c.key">{{ c.values.street }}, {{ c.values.city }} · {{ formatNumber(c.values.living_area_m2, 1) }} m² · {{ formatMoney(c.values.rent_per_m2) }}/m²</li></ul>
                </div>
            </section-card>

            <section-card :title="t('immo.contracts.rd.docs')" icon="mdi-paperclip">
                <immo-attachment-tab kind="documents" entity_type="rent_increase" :entity_id="rec.key" />
            </section-card>

            <div class="immo-rd__foot">
                <v-btn v-if="can_withdraw" variant="text" color="error" prepend-icon="mdi-undo" @click="withdraw_open = true">{{ t('immo.contracts.rd.withdraw') }}</v-btn>
            </div>
        </div>

        <v-dialog v-model="consent_open" max-width="520" :fullscreen="display.smAndDown.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.contracts.rd.record') }} · {{ consent.name }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="consent_open = false" /></v-card-title>
                <v-card-text>
                    <v-alert v-if="consent_error" type="error" variant="tonal" density="compact" class="immo-rd__gap">{{ consent_error }}</v-alert>
                    <v-radio-group v-model="consent.status_code" :label="t('immo.contracts.rd.status')">
                        <v-radio value="given" :label="t('immo.contracts.rd.opt_given')" />
                        <v-radio value="partial" :label="t('immo.contracts.rd.opt_partial')" />
                        <v-radio value="refused" :label="t('immo.contracts.rd.opt_refused')" />
                        <v-radio value="revoked" :label="t('immo.contracts.rd.opt_revoked')" />
                    </v-radio-group>
                    <v-text-field v-if="consent.status_code === 'partial'" v-model.number="consent.amount" type="number" step="0.01" suffix="€" :label="t('immo.contracts.rd.partial_amount')" :hint="t('immo.contracts.rd.partial_hint', { amount: formatMoney(v.requested_amount) })" persistent-hint />
                    <v-text-field v-model="consent.received_on" type="date" :label="t('immo.contracts.rd.rec_label')" />
                    <v-text-field v-model="consent.consent_on" type="date" :label="t('immo.contracts.rd.consent_on')" />
                    <v-text-field v-model="consent.note" :label="t('immo.contracts.dep.note')" />
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="consent_open = false">{{ t('immo.cancel') }}</v-btn><v-btn color="primary" variant="flat" :loading="busy === 'consent'" @click="save_consent">{{ t('immo.save') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="withdraw_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.contracts.rd.withdraw') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="withdraw_open = false" /></v-card-title>
                <v-card-text><p class="immo-rd__hint">{{ t('immo.contracts.rd.withdraw_hint') }}</p><v-text-field v-model="withdraw_reason" :label="t('immo.contracts.rd.withdraw_reason')" autofocus /></v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="withdraw_open = false">{{ t('immo.cancel') }}</v-btn><v-btn color="error" variant="flat" :loading="busy === 'withdraw'" @click="do_action('withdraw')">{{ t('immo.contracts.rd.withdraw') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>

        <immo-compliance-dialog v-model="check_open" entity_type="rent_increase" :entity_id="Number(route.params.id)" />
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useRoute } from 'vue-router'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney, formatNumber, formatPercent } from '../../composables/useImmoFormat.js'
import ImmoAttachmentTab from '../../components/immo-attachment-tab.vue'
import ImmoComplianceDialog from '../../components/compliance/immo-compliance-dialog.vue'
import { daysUntil, todayIso } from '../../components/contracts/contracts-common.js'

const route = useRoute()
const { t } = useI18n()
const store = immoStore()
const display = useDisplay()

const rec = ref(null)
const recipients = ref([])
const comparables = ref([])
const loading = ref(false)
const error = ref(null)
const busy = ref('')
const action_error = ref('')
const check_open = ref(false)
const consent_open = ref(false)
const consent = reactive({})
const consent_error = ref('')
const withdraw_open = ref(false)
const withdraw_reason = ref('')

const v = computed(() => rec.value?.values || {})
const head_title = computed(() => rec.value ? `${rec.value.labels.increase_kind_code || t('immo.contracts.rd.title')} · ${rec.value.labels.contract_id || ''}` : t('immo.contracts.rd.title'))
const head_subtitle = computed(() => (v.value.status_code === 'effective' ? t('immo.contracts.rd.sub_effective') : t('immo.contracts.rd.subtitle')))
const back_to = computed(() => (v.value.contract_id ? { name: 'immo-contract', params: { id: String(v.value.contract_id) }, query: { tab: 'increases' } } : { name: 'immo-rent-increases' }))
const status_color = computed(() => ({ effective: 'success', consented: 'success', refused: 'error', withdrawn: 'default', lapsed: 'warning', sent: 'info', delivered: 'info' })[v.value.status_code])
const can_consent = computed(() => ['sent', 'delivered', 'partially_consented', 'refused', 'lapsed', 'consented'].includes(v.value.status_code) && store.can('rent_increase.write'))
const can_withdraw = computed(() => !['effective', 'withdrawn', 'superseded', 'void'].includes(v.value.status_code) && store.can('rent_increase.write'))
const needs_consent = computed(() => ['sec_558', 'agreement', 'sec_559'].includes(v.value.increase_kind_code) || recipients.value.some(r => r.values.consent_status_code !== 'not_required'))

const next = computed(() => {
  const s = v.value.status_code
  if (['draft', 'calculated', 'approved'].includes(s)) return { type: 'info', icon: 'mdi-lightbulb-on-outline', text: t('immo.contracts.rd.next_draft'), action: null }
  if (['sent', 'delivered'].includes(s)) return { type: 'info', icon: 'mdi-timer-sand', text: t('immo.contracts.rd.next_sent', { date: v.value.consent_deadline ? formatDate(v.value.consent_deadline) : '–' }), action: null }
  if (s === 'partially_consented') return { type: 'warning', icon: 'mdi-account-clock-outline', text: t('immo.contracts.rd.next_partial'), action: null }
  if (s === 'consented') return { type: 'success', icon: 'mdi-check-circle-outline', text: t('immo.contracts.rd.next_consented'), action: 'apply' }
  if (s === 'refused' || s === 'lapsed') return { type: 'warning', icon: 'mdi-alert-outline', text: t('immo.contracts.rd.next_refused', { date: v.value.suit_deadline ? formatDate(v.value.suit_deadline) : '–' }), action: null }
  if (s === 'effective') return { type: 'success', icon: 'mdi-check-all', text: t('immo.contracts.rd.next_effective'), action: null }
  return { type: 'info', icon: 'mdi-information-outline', text: t('immo.contracts.rd.next_closed'), action: null }
})
function deadline_chip(d) {
    const n = daysUntil(d)
    if (n === null) return ''
    return n < 0 ? t('immo.contracts.rd.passed', { n: -n }) : t('immo.contracts.rd.in_days', { n })
}

async function load() {
    loading.value = true
    error.value = null
    try {
        const id = Number(route.params.id)
        rec.value = await store.immoCall('entityGet', { entity: 'rent_increases_immo', id })
        const [rr, cc] = await Promise.all([
            store.immoCall('entityList', { entity: 'rent_increase_recipients_immo', filter: [{ column: 'rent_increase_id', op: 'eq', value: id }], limit: 50, columns: ['party_id', 'consent_status_code', 'consent_on', 'consent_amount', 'received_on', 'sent_on'] }),
            store.immoCall('entityList', { entity: 'rent_increase_comparables_immo', filter: [{ column: 'rent_increase_id', op: 'eq', value: id }], limit: 20, columns: ['street', 'city', 'living_area_m2', 'rent_per_m2'] }).catch(() => ({ rows: [] })),
        ])
        recipients.value = rr.rows || []
        comparables.value = cc.rows || []
    } catch (e) { error.value = e } finally { loading.value = false }
}
function open_consent(r) {
    consent_error.value = ''
    Object.keys(consent).forEach(k => delete consent[k])
    Object.assign(consent, { party_id: r.values.party_id, name: r.labels.party_id, status_code: r.values.consent_status_code === 'requested' || !r.values.consent_status_code ? 'given' : r.values.consent_status_code, amount: r.values.consent_amount ? Number(r.values.consent_amount) : null, received_on: r.values.received_on || v.value.received_on || '', consent_on: r.values.consent_on || todayIso(), note: '' })
    consent_open.value = true
}
async function save_consent() {
    busy.value = 'consent'
    consent_error.value = ''
    try {
        const partial = consent.status_code === 'partial'
        await store.immoCall('recordConsent', { rent_increase_id: rec.value.key, party_id: consent.party_id, status_code: partial ? 'given' : consent.status_code, amount: partial ? consent.amount : undefined, consent_on: consent.consent_on || undefined, received_on: consent.received_on || undefined, note: consent.note || undefined })
        consent_open.value = false
        await load()
    } catch (e) { consent_error.value = store.errorText(e) } finally { busy.value = '' }
}
async function do_action(a) {
    busy.value = a
    action_error.value = ''
    try {
        if (a === 'apply') await store.immoCall('applyRentIncrease', { rent_increase_id: rec.value.key })
        else if (a === 'withdraw') { await store.immoCall('withdrawRentIncrease', { rent_increase_id: rec.value.key, reason: withdraw_reason.value || undefined }); withdraw_open.value = false }
        await load()
    } catch (e) { action_error.value = store.errorText(e) } finally { busy.value = '' }
}

watch(() => route.params.id, load)
onMounted(load)
</script>

<style scoped>
.immo-rd__next { margin-bottom: var(--oserp-gap-lg); }
.immo-rd__cards { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-lg); }
.immo-rd__card { flex: 1 1 11rem; display: flex; flex-direction: column; padding: var(--oserp-gap) var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); }
.immo-rd__card--main { background: var(--oserp-primary-faint); }
.immo-rd__card span, .immo-rd__card small, .immo-rd__hint, .immo-rd__muted { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-rd__card strong { font-size: 1.375rem; }
.immo-rd__kv { display: grid; grid-template-columns: minmax(10rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0 0 var(--oserp-gap); }
.immo-rd__kv dd { margin: 0; }
.immo-rd__chip { margin-left: var(--oserp-gap-sm); }
.immo-rd__num { text-align: right; white-space: nowrap; }
.immo-rd__act { text-align: right; white-space: nowrap; }
.immo-rd__gap { margin-bottom: var(--oserp-gap); }
.immo-rd__foot { margin-top: var(--oserp-gap-lg); }
.immo-rd__stack { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.immo-rd__stack > * { margin-bottom: 0; }
@media (max-width: 600px) { .immo-rd__kv { grid-template-columns: 1fr; } }
</style>
