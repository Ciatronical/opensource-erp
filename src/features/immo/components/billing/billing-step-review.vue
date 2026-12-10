<!-- src/features/immo/components/billing/billing-step-review.vue -->
<!--
    Schritt 5 – Rechtsprüfung: alle Befunde nach Schwere (sperrend, bestätigungspflichtig, Hinweis) mit Rechtsgrundlage, Folge und dem, was zu tun
    ist; Bestätigen mit Begründung (confirmComplianceFinding); Formprüfung je Mieterabrechnung (getSettlementFormCheck). Die Prüfung läuft in der Datenbank.
-->
<template>
    <div>
        <section-card :title="t('immo.bill.review.title')" icon="mdi-scale-balance">
            <template #actions>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-refresh" class="immo-bill-touch" data-bill="review" :loading="work.busy.value === 'review'" :disabled="!can_review" @click="runReview">{{ t('immo.bill.review.again') }}</v-btn>
            </template>
            <p class="immo-bill-step__intro">{{ t('immo.bill.review.intro') }}</p>
            <v-alert v-if="!work.calculated.value" type="info" variant="tonal" icon="mdi-calculator-variant-outline">
                {{ t('immo.bill.review.not_calculated') }} <a href="#" @click.prevent="work.goStep('result')">{{ t('immo.bill.review.to_calc') }}</a>
            </v-alert>
            <template v-else>
                <v-alert v-if="!work.locked.value" :type="gate_ok ? 'success' : 'error'" variant="tonal" :icon="gate_ok ? 'mdi-check-circle-outline' : 'mdi-hand-back-left'" class="mb-3" data-bill="gate">
                    <strong>{{ gate_ok ? t('immo.bill.review.gate_ok') : t('immo.bill.review.gate_blocked') }}</strong>
                    <div v-if="!gate_ok" class="immo-bill-step__sub">{{ t('immo.bill.review.gate_why', { blocking: work.blocking.value.length, confirm: work.to_confirm.value.length }) }}</div>
                </v-alert>
                <div class="immo-bill-step__chips">
                    <v-chip color="error" variant="tonal" prepend-icon="mdi-hand-back-left" :class="{ 'immo-bill-step__zero': !work.blocking.value.length }">{{ t('immo.bill.review.c_blocking', { n: work.blocking.value.length }) }}</v-chip>
                    <v-chip color="warning" variant="tonal" prepend-icon="mdi-alert-outline" :class="{ 'immo-bill-step__zero': !work.to_confirm.value.length }">{{ t('immo.bill.review.c_confirm', { n: work.to_confirm.value.length }) }}</v-chip>
                    <v-chip color="success" variant="tonal" prepend-icon="mdi-check" :class="{ 'immo-bill-step__zero': !confirmed.length }">{{ t('immo.bill.review.c_confirmed', { n: confirmed.length }) }}</v-chip>
                    <v-chip color="info" variant="tonal" prepend-icon="mdi-information-outline" :class="{ 'immo-bill-step__zero': !infos.length }">{{ t('immo.bill.review.c_info', { n: infos.length }) }}</v-chip>
                </div>
                <v-alert v-if="!work.findings.value.length" type="success" variant="tonal">{{ t('immo.bill.review.none') }}</v-alert>

                <template v-for="sec in sections" :key="sec.key">
                    <div v-if="sec.list.length" class="immo-bill-review__sec">
                        <h4 class="immo-bill-review__h"><v-icon :color="sec.color" size="small">{{ sec.icon }}</v-icon> {{ t(`immo.bill.review.sec_${sec.key}`) }}</h4>
                        <article v-for="f in sec.list" :key="f.id" class="immo-bill-finding" :class="`immo-bill-finding--${sec.key}`" :data-finding="f.rule_code">
                            <div class="immo-bill-finding__head">
                                <strong>{{ f.rule_name }}</strong>
                                <v-chip v-if="f.legal_ref" size="x-small" variant="outlined">{{ f.legal_ref }}</v-chip>
                                <v-chip v-if="f.status_code === 'confirmed'" size="x-small" color="success" variant="tonal" prepend-icon="mdi-check">{{ t('immo.bill.review.confirmed') }}</v-chip>
                            </div>
                            <p class="immo-bill-finding__msg">{{ f.message }}</p>
                            <p v-if="f.consequence" class="immo-bill-finding__row"><strong class="immo-bill-lbl">{{ t('immo.bill.review.consequence') }}:</strong> {{ f.consequence }}</p>
                            <p class="immo-bill-finding__row">
                                <strong class="immo-bill-lbl">{{ t('immo.bill.review.todo') }}:</strong>
                                <template v-if="f.status_code === 'confirmed'">{{ t('immo.bill.review.todo_done', { reason: f.confirmation_reason || '' }) }}</template>
                                <template v-else-if="f.blocks_finalize && !f.confirmable">{{ t('immo.bill.review.todo_fix') }}</template>
                                <template v-else-if="f.confirmable">{{ f.requires_reason ? t('immo.bill.review.todo_confirm_reason') : t('immo.bill.review.todo_confirm') }}</template>
                                <template v-else>{{ t('immo.bill.review.todo_info') }}</template>
                            </p>
                            <div class="immo-bill-finding__acts">
                                <v-btn v-if="target(f)?.route" variant="tonal" size="small" :prepend-icon="target(f).icon" class="immo-bill-touch" :to="target(f).route">{{ t(target(f).label) }}</v-btn>
                                <v-btn v-if="f.status_code === 'open' && f.confirmable && !work.locked.value" color="primary" variant="tonal" size="small" prepend-icon="mdi-check" class="immo-bill-touch" data-bill="confirm-finding" :disabled="!work.store.can('compliance.confirm_deviation')" @click="askConfirm(f)">{{ t('immo.bill.review.confirm') }}</v-btn>
                            </div>
                        </article>
                    </div>
                </template>
            </template>
        </section-card>

        <section-card :title="t('immo.bill.form.title')" icon="mdi-clipboard-check-outline" class="mt-4">
            <p class="immo-bill-step__intro">{{ t('immo.bill.form.intro') }}</p>
            <v-progress-linear v-if="form_loading" indeterminate />
            <v-alert v-if="!work.tenants.value.length" type="info" variant="tonal" density="compact">{{ t('immo.bill.prepay.no_tenants') }}</v-alert>
            <ul v-else class="immo-bill-list">
                <li v-for="r in work.tenants.value" :key="r.id" class="immo-bill-list__item immo-bill-form__item">
                    <div class="immo-bill-list__text">
                        <strong>{{ r.recipient_name }}</strong> <span class="immo-bill-step__sub">{{ r.unit_label }}</span>
                        <ul v-if="form[r.id]?.missing?.length" class="immo-bill-form__missing">
                            <li v-for="m in form[r.id].missing" :key="m.code"><v-icon size="small" :color="SEVERITY_COLOR[m.severity]">{{ SEVERITY_ICON[m.severity] }}</v-icon> {{ m.missing_text || m.message }}</li>
                        </ul>
                    </div>
                    <v-chip v-if="form[r.id]" size="small" variant="tonal" :color="form[r.id].missing?.length ? 'warning' : 'success'" :prepend-icon="form[r.id].missing?.length ? 'mdi-alert-outline' : 'mdi-check'">{{ form[r.id].missing?.length ? t('immo.bill.form.incomplete', { n: form[r.id].missing.length }) : t('immo.bill.form.complete') }}</v-chip>
                </li>
            </ul>
            <v-alert v-if="form_error" type="error" variant="tonal" density="compact" class="mt-3">{{ form_error }}</v-alert>
        </section-card>

        <billing-reason-dialog v-model="confirm_open" :title="t('immo.bill.review.confirm_title')" :text="confirm_f?.message || ''" :confirm="t('immo.bill.review.confirm')" :busy="work.busy.value === 'confirm'" :error="confirm_error" :required="true" @confirm="doConfirm" />
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import BillingReasonDialog from './billing-reason-dialog.vue'
import { useSettlementWork } from './useSettlementWork.js'
import { SEVERITY_COLOR, SEVERITY_ICON, findingTarget } from './billing.lib.js'
import './billing-step.css'

const { t } = useI18n()
const work = useSettlementWork()
const can_review = computed(() => work.editable.value && work.calculated.value && work.store.can('settlement.calculate'))
const target = (f) => findingTarget(f)

const confirmed = computed(() => work.findings.value.filter(f => f.status_code === 'confirmed'))
const infos = computed(() => work.findings.value.filter(f => f.status_code === 'open' && !f.blocks_finalize && f.severity_code !== 'warning'))
/** Sperrende Befunde und Warnungen ohne Bestätigung kommen mit ihren Kennzeichen aus der Datenbank; das Tor beim Festschreiben prüft die Datenbank noch einmal */
const gate_ok = computed(() => !work.blocking.value.length && !work.to_confirm.value.length)
const sections = computed(() => [
    { key: 'blocking', color: 'error', icon: 'mdi-hand-back-left', list: work.blocking.value },
    { key: 'confirm', color: 'warning', icon: 'mdi-alert-outline', list: work.to_confirm.value },
    { key: 'confirmed', color: 'success', icon: 'mdi-check', list: confirmed.value },
    { key: 'info', color: 'info', icon: 'mdi-information-outline', list: infos.value },
])

async function runReview() { await work.run('review', 'reviewSettlement', { settlement_id: work.settlement_id.value }, { success: 'immo.bill.review.reviewed' }) }

const confirm_open = ref(false)
const confirm_f = ref(null)
const confirm_error = ref('')
function askConfirm(f) { confirm_f.value = f; confirm_error.value = ''; confirm_open.value = true }
async function doConfirm(reason) {
    confirm_error.value = ''
    try {
        await work.run('confirm', 'confirmComplianceFinding', { finding_id: confirm_f.value.id, reason }, { success: 'immo.bill.review.confirmed_ok', throwError: true })
        confirm_open.value = false
    } catch (e) { confirm_error.value = work.store.errorText(e) }
}

// Formprüfung je Mieterabrechnung (ein Batch)
const form = ref({})
const form_loading = ref(false)
const form_error = ref('')
async function loadForms() {
    const rows = work.tenants.value
    if (!rows.length) return
    form_loading.value = true; form_error.value = ''
    try {
        const res = await work.store.immoBatch(rows.map(r => ({ fn: 'getSettlementFormCheck', payload: { settlement_tenant_id: r.id } })))
        form.value = Object.fromEntries(rows.map((r, i) => [r.id, res[i]?.form_check || null]))
    } catch (e) { form_error.value = work.store.errorText(e) } finally { form_loading.value = false }
}
watch(() => work.head.value?.calculated_at, loadForms)
onMounted(loadForms)
</script>

<style scoped>
.immo-bill-review__sec { margin-top: var(--oserp-gap); }
.immo-bill-review__h { margin: 0 0 var(--oserp-gap-sm); font-size: 1rem; display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.immo-bill-finding { border: 1px solid var(--oserp-border-soft); border-left-width: 4px; border-radius: var(--oserp-radius-sm); padding: var(--oserp-gap-sm) var(--oserp-gap); margin-bottom: var(--oserp-gap-sm); background: var(--oserp-surface); }
.immo-bill-finding--blocking { border-left-color: rgb(var(--v-theme-error)); }
.immo-bill-finding--confirm { border-left-color: rgb(var(--v-theme-warning)); }
.immo-bill-finding--confirmed { border-left-color: rgb(var(--v-theme-success)); }
.immo-bill-finding--info { border-left-color: rgb(var(--v-theme-info)); }
.immo-bill-finding__head { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); align-items: center; }
.immo-bill-finding__msg { margin: var(--oserp-gap-xs) 0; overflow-wrap: anywhere; }
.immo-bill-finding__row { margin: var(--oserp-gap-xs) 0; font-size: 0.9375rem; }
.immo-bill-finding__acts { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap-sm); }
.immo-bill-form__missing { margin: var(--oserp-gap-xs) 0 0; padding: 0; list-style: none; font-size: 0.875rem; }
</style>
