<!-- src/features/immo/components/billing/billing-step-finalize.vue -->
<!--
    Schritt 6 – Festschreiben: Zusammenfassung, Bedingungen (berechnet, keine sperrenden Befunde, Warnungen bestätigt) und der deutliche Rückfragedialog.
    Nach dem Festschreiben ist die Abrechnung gesperrt; Änderungen nur über eine neue Fassung (mit Begründung). Weitere Aktionen: stornieren, abschließen.
    Das Tor prüft die Datenbank (finalizeSettlement); die Bedingungen hier sind nur die sichtbare Vorabanzeige.
-->
<template>
    <div>
        <section-card :title="t('immo.bill.fin.title')" icon="mdi-lock-check-outline">
            <p class="immo-bill-step__intro">{{ t('immo.bill.fin.intro') }}</p>

            <template v-if="work.locked.value">
                <v-alert type="success" variant="tonal" icon="mdi-lock-outline" class="mb-3" data-bill="locked">
                    <strong>{{ t('immo.bill.fin.locked_title') }}</strong>
                    <div class="immo-bill-step__sub">{{ t('immo.bill.fin.locked_text', { date: formatDate(work.head.value.finalized_at) }) }}</div>
                </v-alert>
                <div class="immo-bill-step__bar">
                    <v-btn variant="tonal" prepend-icon="mdi-account-details-outline" class="immo-bill-touch" @click="work.goStep('tenants')">{{ t('immo.bill.fin.to_tenants') }}</v-btn>
                    <v-btn v-if="work.status.value?.allows_new_version !== false" variant="tonal" color="warning" prepend-icon="mdi-source-branch" class="immo-bill-touch" data-bill="new-version" :disabled="!work.store.can('settlement.reopen')" @click="ask('version')">{{ t('immo.bill.fin.new_version') }}</v-btn>
                    <v-btn variant="tonal" color="success" prepend-icon="mdi-check-all" class="immo-bill-touch" data-bill="close" :disabled="!work.store.can('settlement.send')" :loading="work.busy.value === 'close'" @click="doClose">{{ t('immo.bill.fin.close') }}</v-btn>
                    <v-btn variant="text" color="error" prepend-icon="mdi-cancel" class="immo-bill-touch" data-bill="cancel" :disabled="!work.store.can('settlement.reopen')" @click="ask('cancel')">{{ t('immo.bill.fin.cancel') }}</v-btn>
                </div>
                <p class="immo-bill-step__sub">{{ t('immo.bill.fin.version_hint') }}</p>
            </template>

            <template v-else>
                <ul class="immo-bill-list">
                    <li v-for="c in conditions" :key="c.key" class="immo-bill-list__item" :data-cond="c.key">
                        <v-icon :color="c.ok ? 'success' : 'error'" class="immo-bill-list__icon">{{ c.ok ? 'mdi-check-circle-outline' : 'mdi-close-circle-outline' }}</v-icon>
                        <div class="immo-bill-list__text">
                            <div>{{ c.text }}</div>
                            <div v-if="!c.ok && c.step" class="immo-bill-step__sub"><a href="#" @click.prevent="work.goStep(c.step)">{{ t(`immo.bill.steps.${c.step}`) }}</a></div>
                        </div>
                    </li>
                </ul>
                <div class="immo-bill-step__bar mt-3">
                    <v-btn color="primary" variant="flat" size="large" prepend-icon="mdi-lock-check" class="immo-bill-touch" data-bill="finalize" :disabled="!can_try" @click="openFinalize">{{ t('immo.bill.fin.go') }}</v-btn>
                    <span v-if="!ready" class="immo-bill-step__sub">{{ t('immo.bill.fin.not_ready') }}</span>
                </div>
            </template>
        </section-card>

        <section-card v-if="work.predecessor_id.value || work.successor_id.value" :title="t('immo.bill.fin.versions')" icon="mdi-source-branch" class="mt-4">
            <div class="immo-bill-step__links">
                <v-btn v-if="work.predecessor_id.value" variant="tonal" prepend-icon="mdi-arrow-left" class="immo-bill-touch" :to="{ name: 'immo-settlement', params: { id: work.predecessor_id.value } }">{{ t('immo.bill.fin.predecessor') }}</v-btn>
                <v-btn v-if="work.successor_id.value" variant="tonal" prepend-icon="mdi-arrow-right" class="immo-bill-touch" :to="{ name: 'immo-settlement', params: { id: work.successor_id.value } }">{{ t('immo.bill.fin.successor') }}</v-btn>
            </div>
        </section-card>

        <!-- Festschreiben: deutliche Rückfrage, offene Warnungen mit Begründung -->
        <v-dialog v-model="fin_open" :fullscreen="display.smAndDown.value" max-width="640" persistent>
            <v-card data-bill="finalize-dialog">
                <v-card-title class="d-flex align-center">{{ t('immo.bill.fin.dialog_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="fin_open = false" /></v-card-title>
                <v-card-text>
                    <v-alert type="warning" variant="tonal" icon="mdi-lock-alert-outline" class="mb-3">{{ t('immo.bill.fin.dialog_text') }}</v-alert>
                    <div class="immo-bill-fin__sum">
                        <span v-for="x in summary" :key="x.key"><span class="immo-bill-step__sub">{{ t(`immo.bill.sum.${x.key}`) }}</span> <strong>{{ formatMoney(x.value) }}</strong></span>
                    </div>
                    <template v-if="work.to_confirm.value.length">
                        <p class="mt-3">{{ t('immo.bill.fin.confirm_intro') }}</p>
                        <div v-for="f in work.to_confirm.value" :key="f.id" class="immo-bill-fin__conf">
                            <div><strong>{{ f.rule_name }}</strong></div>
                            <div class="immo-bill-step__sub">{{ f.message }}</div>
                            <v-text-field v-model="reasons[f.id]" :label="t('immo.bill.reason.label')" density="compact" hide-details="auto" :data-bill="`conf-reason`" />
                        </div>
                    </template>
                    <v-alert v-if="fin_error" type="error" variant="tonal" density="compact" class="mt-3" data-bill="fin-error">
                        {{ fin_error }}
                        <div v-if="fin_stale" class="mt-1"><a href="#" @click.prevent="recalc">{{ t('immo.bill.fin.recalc') }}</a></div>
                        <ul v-if="blocked_list.length" class="immo-bill-fin__blocked"><li v-for="(b, i) in blocked_list" :key="i">{{ b }}</li></ul>
                    </v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" class="immo-bill-touch" :disabled="work.busy.value === 'finalize'" @click="fin_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" class="immo-bill-touch" data-bill="finalize-ok" :loading="work.busy.value === 'finalize'" :disabled="!confirmations_ok" @click="doFinalize">{{ t('immo.bill.fin.dialog_ok') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <billing-reason-dialog v-model="reason_open" :title="reason_kind === 'cancel' ? t('immo.bill.fin.cancel_title') : t('immo.bill.fin.version_title')" :text="reason_kind === 'cancel' ? t('immo.bill.fin.cancel_text') : t('immo.bill.fin.version_text')" :confirm="reason_kind === 'cancel' ? t('immo.bill.fin.cancel') : t('immo.bill.fin.new_version')" :color="reason_kind === 'cancel' ? 'error' : 'warning'" :busy="work.busy.value === 'reason'" :error="reason_error" :required="true" @confirm="doReason" />
    </div>
</template>

<script setup>
import { computed, reactive, ref } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import BillingReasonDialog from './billing-reason-dialog.vue'
import { useSettlementWork } from './useSettlementWork.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import './billing-step.css'

const { t } = useI18n()
const display = useDisplay()
const work = useSettlementWork()

/** Sichtbare Vorabanzeige; die verbindliche Prüfung macht die Datenbank beim Festschreiben */
const conditions = computed(() => [
    { key: 'calculated', ok: work.calculated.value, text: t('immo.bill.fin.c_calculated'), step: 'result' },
    { key: 'blocking', ok: !work.blocking.value.length, text: t('immo.bill.fin.c_blocking', { n: work.blocking.value.length }), step: 'review' },
    { key: 'confirm', ok: !work.to_confirm.value.length, text: t('immo.bill.fin.c_confirm', { n: work.to_confirm.value.length }), step: 'review' },
])
const ready = computed(() => conditions.value[0].ok && conditions.value[1].ok)
const can_try = computed(() => ready.value && work.editable.value && work.store.can('settlement.finalize'))

const summary = computed(() => {
    const rows = work.tenants.value
    const sum = (k) => rows.reduce((a, r) => a + Number(r[k] || 0), 0)
    return [{ key: 'costs', value: sum('total_costs') }, { key: 'prepaid', value: sum('prepay_used') }, { key: 'balance', value: sum('balance') }]
})

const fin_open = ref(false)
const fin_error = ref('')
const fin_stale = ref(false)
const blocked_list = ref([])
const reasons = reactive({})
const confirmations_ok = computed(() => work.to_confirm.value.every(f => !f.requires_reason || (reasons[f.id] || '').trim()))

function openFinalize() {
    fin_error.value = ''; fin_stale.value = false; blocked_list.value = []
    for (const f of work.to_confirm.value) if (!(f.id in reasons)) reasons[f.id] = ''
    fin_open.value = true
}

async function doFinalize() {
    fin_error.value = ''; fin_stale.value = false; blocked_list.value = []
    const confirmations = work.to_confirm.value.map(f => ({ finding_id: f.id, reason: (reasons[f.id] || '').trim() }))
    try {
        await work.run('finalize', 'finalizeSettlement', { settlement_id: work.settlement_id.value, confirmations }, { success: 'immo.bill.fin.done', throwError: true })
        fin_open.value = false
    } catch (e) {
        fin_error.value = work.store.errorText(e)
        fin_stale.value = e.code === 'IMMO_STALE'
        const p = e.params || {}
        blocked_list.value = [...(p.blocking || []), ...(p.warning_open || []), ...(p.clarifications || [])].map(x => x?.message || x?.rule_name || x?.title || '').filter(Boolean)
        await work.load({ quiet: true })
    }
}

async function recalc() { fin_open.value = false; work.goStep('result'); await work.calculateAndReview() }

async function doClose() { await work.run('close', 'closeSettlement', { settlement_id: work.settlement_id.value }, { success: 'immo.bill.fin.closed' }) }

// Neue Fassung / Stornieren mit Begründung
const reason_open = ref(false)
const reason_kind = ref('version')
const reason_error = ref('')
function ask(kind) { reason_kind.value = kind; reason_error.value = ''; reason_open.value = true }
async function doReason(reason) {
    reason_error.value = ''
    try {
        if (reason_kind.value === 'cancel') {
            await work.run('reason', 'cancelSettlement', { settlement_id: work.settlement_id.value, reason }, { success: 'immo.bill.fin.cancelled', throwError: true })
        } else {
            const res = await work.run('reason', 'newSettlementVersion', { settlement_id: work.settlement_id.value, reason }, { reload: false, throwError: true })
            toast.success(t('immo.bill.fin.version_done'))
            const new_id = res?.settlement_id ?? res?.version?.settlement_id
            if (new_id) {
                reason_open.value = false
                work.go_settlement(new_id)
                return
            }
            await work.load({ quiet: true })
        }
        reason_open.value = false
    } catch (e) { reason_error.value = work.store.errorText(e) }
}
</script>

<style scoped>
.immo-bill-fin__sum { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); }
.immo-bill-fin__conf { margin-top: var(--oserp-gap-sm); padding: var(--oserp-gap-sm); border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); }
.immo-bill-fin__blocked { margin: var(--oserp-gap-xs) 0 0; padding-inline-start: var(--oserp-gap-lg, 1.25rem); }
</style>
