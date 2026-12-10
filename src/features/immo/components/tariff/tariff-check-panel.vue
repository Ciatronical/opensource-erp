<!-- src/features/immo/components/tariff/tariff-check-panel.vue -->
<!--
    Ergebnis des Tarifchecks (checkTariff) in verständlichen Sätzen: Urteil und Ampel, die Gründe der Warnung, die Rechtslage der
    Grundversorgung (Frist und Rechtsgrundlage kommen aus den Rechtsparametern der Datenbank), das Kündigungsfenster und die Kennzahlen.
    Alle Zahlen, Termine und Urteile liefert die Datenbank; hier werden sie nur in Sätze gesetzt.

    Props: check (Antwort von checkTariff), contract (Antwort von getSupplyContract.contract)
-->
<template>
    <div class="tf-check">
        <v-alert :type="alert_type" variant="tonal" :icon="ampelOf(check.ampel).icon" class="tf-check__verdict" :data-verdict="check.verdict_code" data-test="check-verdict">
            <div class="tf-check__title">{{ t(`immo.tariff.verdict.${check.verdict_code}`) }}</div>
            <p class="tf-check__text">{{ verdict_text }}</p>
        </v-alert>

        <section-card v-if="reasons.length" :title="t('immo.tariff.check.why')" icon="mdi-format-list-bulleted">
            <ul class="tf-check__reasons">
                <li v-for="r in reasons" :key="r.key" :data-flag="r.code">
                    <v-icon :icon="r.icon" :color="r.color" size="small" />
                    <span>{{ r.text }}</span>
                </li>
            </ul>
        </section-card>

        <section-card v-if="legal" :title="t('immo.tariff.check.legal_title')" icon="mdi-scale-balance">
            <p>{{ legal }}</p>
        </section-card>

        <section-card :title="t('immo.tariff.check.notice_title')" icon="mdi-calendar-clock-outline">
            <p data-test="notice-text">{{ notice_text }}</p>
            <p v-for="h in hints" :key="h.key" class="tf-check__muted">{{ h.text }}</p>
        </section-card>

        <section-card :title="t('immo.tariff.check.numbers')" icon="mdi-calculator-variant-outline">
            <dl class="tf-check__facts">
                <template v-for="k in kpis" :key="k.label"><dt>{{ k.label }}</dt><dd :class="k.class">{{ k.value }}<small v-if="k.note" class="tf-check__muted"> {{ k.note }}</small></dd></template>
            </dl>
        </section-card>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { unitSymbol } from '../meters/useMeters.js'
import { ampelOf } from './useTariff.js'

const props = defineProps({ check: { type: Object, required: true }, contract: { type: Object, default: null } })
const { t, te } = useI18n()

const alert_type = computed(() => ({ red: 'error', yellow: 'warning', green: 'success' }[props.check.ampel] || 'info'))
const pct = (v) => (v === null || v === undefined ? '' : `${formatNumber(v, 1)} %`)
const ct = (v) => (v === null || v === undefined ? '' : `${formatNumber(Number(v) * 100, 2)} ct`)
const d = (v) => formatDate(v)

const flags = computed(() => props.check.flags || [])
const flag = (code) => flags.value.find(f => f.code === code)
const verdict_text = computed(() => {
    const c = props.check
    return t(`immo.tariff.verdict_text.${c.verdict_code}`, {
        saving: formatMoney(c.saving_year), pct: pct(c.deviation_pct), supplier: props.contract?.supplier_name || '', date: d(c.notice?.earliest_switch_on),
    })
})

function flagText(f) {
    const key = `immo.tariff.flag.${f.code === 'price_guarantee_expired' && !f.expired ? 'price_guarantee_ending' : f.code}`
    if (!te(key)) return t('immo.tariff.flag.other')
    return t(key, {
        saving: formatMoney(f.saving_year), pct: pct(f.deviation_pct), limit: pct(f.threshold_pct), days: f.days ?? '', date: d(f.latest_notice_on || f.price_guarantee_until),
        age: f.age_days ?? '', expired: f.expired ? 1 : 0,
    })
}
const FLAG_VIEW = {
    basic_supply: ['mdi-alert-outline', 'warning'], ersatz_supply: ['mdi-alert-octagon-outline', 'error'], expensive: ['mdi-cash-remove', 'error'],
    price_guarantee_expired: ['mdi-shield-off-outline', 'warning'], notice_soon: ['mdi-calendar-alert', 'warning'], prepayment_mismatch: ['mdi-cash-sync', 'warning'],
}
const reasons = computed(() => flags.value.map((f, i) => {
    const v = FLAG_VIEW[f.code] || ['mdi-information-outline', undefined]
    return { key: `${f.code}${i}`, code: f.code, icon: v[0], color: v[1], text: flagText(f) }
}))

const legal = computed(() => {
    const n = props.check.notice
    if (n?.mode !== 'basic_supply') return ''
    return t('immo.tariff.check.legal_basic', { days: n.notice_days ?? '', ref: n.legal_ref || '' })
})

const notice_text = computed(() => {
    const n = props.check.notice || {}
    const sw = d(n.earliest_switch_on)
    if (n.mode === 'basic_supply') return t('immo.tariff.notice.basic_supply', { days: n.notice_days ?? '', date: sw })
    switch (n.window_state) {
        case 'anytime': return t('immo.tariff.notice.anytime', { date: sw })
        case 'open': return t('immo.tariff.notice.open', { last: d(n.latest_notice_on), n: n.days_to_deadline ?? '', end: d(n.earliest_end_on) })
        case 'not_yet': return t('immo.tariff.notice.not_yet', { last: d(n.latest_notice_on), opens: d(n.window_opens_on) })
        case 'expires': return n.earliest_end_on ? t('immo.tariff.notice.expires', { end: d(n.earliest_end_on) }) : t('immo.tariff.notice.expires_unknown')
        case 'ended': return t('immo.tariff.notice.ended')
        default: return t('immo.tariff.notice.unknown')
    }
})
const hints = computed(() => (props.check.notice?.hints || []).concat(props.check.hints || [])
    .filter((h, i, a) => a.findIndex(x => x.code === h.code) === i)
    .map((h, i) => ({ key: h.code + i, text: te(`immo.tariff.hint.${h.code}`) ? t(`immo.tariff.hint.${h.code}`, { date: d(h.date), n: h.periods ?? '' }) : '' }))
    .filter(h => h.text))

const kpis = computed(() => {
    const c = props.check
    const q = c.quantity || {}
    const out = []
    const unit = unitSymbol(q.unit_code)
    out.push({ label: t('immo.tariff.check.consumption'), value: q.annual !== null && q.annual !== undefined ? `${formatNumber(q.annual, 0)} ${unit}` : t('immo.tariff.check.none'), note: t(`immo.tariff.basis.${q.basis || 'none'}`) })
    out.push({ label: t('immo.tariff.check.annual_cost'), value: c.annual_cost !== null && c.annual_cost !== undefined ? formatMoney(c.annual_cost) : t('immo.tariff.check.none') })
    if (c.effective_price !== null && c.effective_price !== undefined) out.push({ label: t('immo.tariff.check.effective', { unit }), value: ct(c.effective_price), note: t('immo.tariff.check.effective_note') })
    const r = c.reference
    if (r?.found) {
        out.push({ label: t('immo.tariff.check.reference', { unit }), value: ct(r.value), note: t('immo.tariff.check.reference_note', { segment: catLabel('reference_segments_immo', c.segment_code, ''), date: d(r.verified_on), source: r.source || '' }).replace(/\s+/g, ' ') })
        out.push({ label: t('immo.tariff.check.deviation'), value: pct(c.deviation_pct), class: Number(c.deviation_pct) > 0 ? 'tf-check__bad' : '' })
        out.push({ label: t('immo.tariff.check.saving'), value: c.saving_year ? formatMoney(c.saving_year) : formatMoney(0), class: Number(c.saving_year) > 0 ? 'tf-check__bad' : '' })
    } else {
        out.push({ label: t('immo.tariff.check.reference_plain'), value: t('immo.tariff.check.none') })
    }
    if (c.price_guarantee_until) out.push({ label: t('immo.tariff.check.guarantee'), value: d(c.price_guarantee_until) })
    const p = c.prepayment
    if (p?.checked) out.push({ label: t('immo.tariff.check.prepayment'), value: formatMoney(p.payments_year), note: p.mismatch ? t('immo.tariff.check.prepayment_mismatch', { suggested: formatMoney(p.suggested_amount) }) : t('immo.tariff.check.prepayment_ok') })
    return out
})
</script>

<style scoped>
.tf-check { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.tf-check__title { font-weight: var(--oserp-section-title-weight); font-size: 1.05rem; }
.tf-check__text { margin: var(--oserp-gap-xs) 0 0; }
.tf-check__reasons { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.tf-check__reasons li { display: flex; gap: var(--oserp-gap-sm); align-items: flex-start; }
.tf-check__facts { display: grid; grid-template-columns: minmax(8rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0; }
.tf-check__facts dt { color: var(--oserp-text-muted); }
.tf-check__facts dd { margin: 0; overflow-wrap: anywhere; }
.tf-check__muted { color: var(--oserp-text-muted); }
.tf-check__bad { color: rgb(var(--v-theme-error)); font-weight: var(--oserp-section-title-weight); }
@media (max-width: 600px) { .tf-check__facts { grid-template-columns: 1fr; } .tf-check__facts dd { margin-bottom: var(--oserp-gap-sm); } }
</style>
