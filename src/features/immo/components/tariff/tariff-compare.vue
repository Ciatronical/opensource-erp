<!-- src/features/immo/components/tariff/tariff-compare.vue -->
<!--
    „Jetzt vergleichen“: (1) Links zu Vergleichsportalen mit vorbelegter Postleitzahl und Verbrauch (aus checkTariff), (2) ein gefundenes Angebot
    gegen den laufenden Vertrag rechnen (compareTariff), (3) den Wechsel vermerken (switchSupplier: alter Vertrag endet, neuer beginnt).
    An ein Portal gehen nur Postleitzahl und Verbrauch; Namen, Adresse und Vertragsdaten verlassen das System nie.

    Props: contract_id, check (Antwort von checkTariff, enthält die Portale), contract
    Events: switched(new_contract_id)
-->
<template>
    <div class="tf-cmp">
        <section-card :title="t('immo.tariff.compare.portals_title')" icon="mdi-open-in-new">
            <v-alert type="info" variant="tonal" density="compact" icon="mdi-shield-lock-outline" class="tf-cmp__privacy" data-test="privacy-note">
                {{ privacy_text }}
            </v-alert>
            <ul v-if="ready.length" class="tf-cmp__portals">
                <li v-for="p in ready" :key="p.code">
                    <v-btn class="tf-labelled" color="primary" variant="flat" prepend-icon="mdi-open-in-new" :href="p.url" target="_blank" rel="noopener noreferrer" :data-portal="p.code">{{ t('immo.tariff.compare.open_portal', { name: p.name }) }}</v-btn>
                </li>
            </ul>
            <ul v-if="blocked.length" class="tf-cmp__blocked">
                <li v-for="p in blocked" :key="p.code"><v-icon icon="mdi-link-off" size="small" /> {{ t('immo.tariff.compare.blocked', { name: p.name, reason: reason_text(p.blocked_reason) }) }}</li>
            </ul>
            <p v-if="!ready.length && !blocked.length" class="tf-cmp__muted">{{ t('immo.tariff.compare.no_portals') }}</p>
            <p v-if="ready.length" class="tf-cmp__muted">{{ t('immo.tariff.compare.portals_hint') }}</p>
        </section-card>

        <section-card :title="t('immo.tariff.compare.offer_title')" icon="mdi-tag-text-outline">
            <p class="tf-cmp__muted">{{ t('immo.tariff.compare.offer_help') }}</p>
            <v-row density="compact">
                <v-col cols="12" sm="6"><v-text-field v-model="o.tariff_name" :label="t('immo.tariff.compare.offer_name')" data-test="offer-name" /></v-col>
                <v-col cols="12" sm="6"><contracts-lookup v-model="o.supplier_party_id" entity="parties_immo" :label="t('immo.tariff.compare.offer_supplier')" clearable /></v-col>
                <v-col cols="6" sm="3"><v-text-field v-model="o.work_price" inputmode="decimal" :label="t('immo.tariff.compare.offer_work_price', { unit })" suffix="ct" :error-messages="errors.work_price" data-test="offer-work" /></v-col>
                <v-col cols="6" sm="3"><v-text-field v-model="o.base_price" inputmode="decimal" :label="t('immo.tariff.compare.offer_base_price')" suffix="€" :error-messages="errors.base_price" data-test="offer-base" /></v-col>
                <v-col cols="6" sm="3"><v-text-field v-model="o.bonus_amount" inputmode="decimal" :label="t('immo.tariff.compare.offer_bonus')" suffix="€" :error-messages="errors.bonus_amount" /></v-col>
                <v-col cols="6" sm="3"><v-text-field v-model="o.price_guarantee_until" type="date" :label="t('immo.tariff.compare.offer_guarantee')" clearable /></v-col>
                <v-col cols="12" sm="6"><v-text-field v-model="o.switch_date" type="date" :label="t('immo.tariff.compare.switch_date')" :hint="earliest_hint" persistent-hint /></v-col>
            </v-row>
            <div class="tf-cmp__actions">
                <v-btn class="tf-labelled" color="primary" variant="flat" prepend-icon="mdi-scale-balance" :loading="comparing" data-test="offer-compare" @click="compare">{{ t('immo.tariff.compare.calc') }}</v-btn>
            </div>
            <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(error) }}</v-alert>

            <div v-if="res" class="tf-cmp__result" data-test="offer-result" :data-recommendation="res.recommendation">
                <v-alert :type="rec_type" variant="tonal" density="compact">
                    <strong>{{ t(`immo.tariff.compare.rec.${res.recommendation}`) }}</strong>
                    <span v-if="res.recommendation !== 'unclear'"> {{ t('immo.tariff.compare.rec_numbers', { saving: formatMoney(res.saving_year), first: formatMoney(res.saving_first_year) }) }}</span>
                </v-alert>
                <dl class="tf-cmp__facts">
                    <dt /><dd class="tf-cmp__head">{{ t('immo.tariff.compare.now') }}</dd><dd class="tf-cmp__head">{{ t('immo.tariff.compare.offer_col') }}</dd>
                    <dt>{{ t('immo.tariff.check.annual_cost') }}</dt><dd>{{ formatMoney(res.old.annual_cost) }}</dd><dd>{{ formatMoney(res.offer.annual_cost) }}</dd>
                    <dt>{{ t('immo.tariff.compare.price_unit', { unit }) }}</dt><dd>{{ ct(res.old.effective_price) }}</dd><dd>{{ ct(res.offer.effective_price) }}</dd>
                </dl>
                <v-alert v-for="w in res.warnings" :key="w.code" type="warning" variant="tonal" density="compact" class="mt-2">{{ warn_text(w) }}</v-alert>
                <div class="tf-cmp__actions">
                    <v-btn class="tf-labelled" variant="tonal" prepend-icon="mdi-swap-horizontal" :disabled="!can_switch" data-test="switch-open" @click="open_switch">{{ t('immo.tariff.switch.open') }}</v-btn>
                    <span v-if="!can_switch" class="tf-cmp__muted">{{ t('immo.tariff.switch.no_right') }}</span>
                </div>
            </div>
        </section-card>

        <v-dialog v-model="switch_open" :fullscreen="display.smAndDown.value" max-width="520">
            <v-card class="tf">
                <v-card-title class="d-flex align-center">{{ t('immo.tariff.switch.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="switch_open = false" /></v-card-title>
                <v-card-text>
                    <p class="tf-cmp__muted">{{ t('immo.tariff.switch.help') }}</p>
                    <v-text-field v-model="sw.date" type="date" :label="t('immo.tariff.compare.switch_date')" :error-messages="sw_errors.switch_date" data-test="switch-date" />
                    <v-text-field v-model="sw.reason" :label="t('immo.tariff.switch.reason')" />
                    <v-switch v-model="sw.special" color="primary" :label="t('immo.tariff.switch.special')" :hint="t('immo.tariff.switch.special_hint')" persistent-hint />
                    <v-text-field v-if="sw.special" v-model="sw.special_reason" :label="t('immo.tariff.switch.special_reason')" :error-messages="sw_errors.special_notice_reason" />
                    <v-alert v-if="sw_error" type="error" variant="tonal" density="compact" class="mt-2">{{ store.errorText(sw_error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="switch_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="switching" data-test="switch-save" @click="do_switch">{{ t('immo.tariff.switch.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import './tariff.css'
import { computed, reactive, ref } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import { parseNumber, unitSymbol } from '../meters/useMeters.js'
import ContractsLookup from '../contracts/contracts-lookup.vue'

const props = defineProps({ contract_id: { type: [Number, String], required: true }, check: { type: Object, default: null }, contract: { type: Object, default: null } })
const emit = defineEmits(['switched'])
const { t, te } = useI18n()
const display = useDisplay()
const store = immoStore()

const portals = computed(() => props.check?.portals || [])
const ready = computed(() => portals.value.filter(p => p.status === 'ready'))
const blocked = computed(() => portals.value.filter(p => p.status === 'blocked'))
const unit = computed(() => unitSymbol(props.check?.quantity?.unit_code))
const reason_text = (r) => (te(`immo.tariff.compare.reason.${r}`) ? t(`immo.tariff.compare.reason.${r}`) : t('immo.tariff.compare.reason.other'))
const privacy_text = computed(() => {
    const q = props.check?.quantity
    const kwh = q?.details?.annual_quantity_kwh ?? (q?.unit_code === 'kwh' ? q?.annual : null)
    return t('immo.tariff.compare.privacy', { zip: props.check?.zipcode || '–', kwh: kwh !== null && kwh !== undefined ? formatNumber(kwh, 0) : '–' })
})
const earliest_hint = computed(() => (props.check?.notice?.earliest_switch_on ? t('immo.tariff.compare.earliest', { date: formatDate(props.check.notice.earliest_switch_on) }) : ''))

const o = reactive({ tariff_name: '', supplier_party_id: null, work_price: '', base_price: '', bonus_amount: '', price_guarantee_until: '', switch_date: '' })
const errors = ref({})
const error = ref(null)
const comparing = ref(false)
const res = ref(null)
let offer_sent = null

function build_offer() {
    errors.value = {}
    const wp = parseNumber(o.work_price)
    const bp = parseNumber(o.base_price)
    const bonus = parseNumber(o.bonus_amount)
    if (wp === null) errors.value.work_price = t(o.work_price === '' ? 'immo.error.IMMO_REQUIRED' : 'immo.tariff.form.number_invalid')
    if (o.base_price !== '' && bp === null) errors.value.base_price = t('immo.tariff.form.number_invalid')
    if (o.bonus_amount !== '' && bonus === null) errors.value.bonus_amount = t('immo.tariff.form.number_invalid')
    if (Object.keys(errors.value).length) return null
    const prices = [{ price_kind_code: 'work_price', amount: wp, currency: 'ct', unit_code: props.check?.quantity?.unit_code, is_gross: true }]
    if (bp !== null) prices.push({ price_kind_code: 'base_price', amount: bp, currency: 'EUR', per_interval_code: 'monthly', is_gross: true })
    return {
        tariff_name: o.tariff_name || undefined, supplier_party_id: o.supplier_party_id || undefined, prices, bonus_amount: bonus ?? undefined,
        price_guarantee_until: o.price_guarantee_until || undefined, switch_date: o.switch_date || undefined,
    }
}
async function compare() {
    error.value = null; res.value = null
    const offer = build_offer()
    if (!offer) return
    comparing.value = true
    try {
        res.value = await store.immoCall('compareTariff', { contract_id: Number(props.contract_id), offer })
        offer_sent = offer
    } catch (e) {
        const fe = store.fieldErrors(e)
        if (Object.keys(fe).length && fe['offer.prices.amount']) errors.value.work_price = fe['offer.prices.amount']
        else error.value = e
    } finally {
        comparing.value = false
    }
}
const rec_type = computed(() => ({ switch: 'success', stay: 'info', unclear: 'warning' }[res.value?.recommendation] || 'info'))
const warn_text = (w) => (te(`immo.tariff.compare.warn.${w.code}`) ? t(`immo.tariff.compare.warn.${w.code}`, { date: formatDate(w.earliest_switch_on), switch: formatDate(w.switch_date) }) : t('immo.tariff.compare.warn.other'))
const ct = (v) => (v === null || v === undefined ? '–' : `${formatNumber(Number(v) * 100, 2)} ct`)

// Wechsel vermerken
const can_switch = computed(() => store.can('contract.terminate'))
const switch_open = ref(false)
const switching = ref(false)
const sw_error = ref(null)
const sw_errors = ref({})
const sw = reactive({ date: '', reason: '', special: false, special_reason: '' })
function open_switch() {
    sw.date = o.switch_date || res.value?.earliest_switch_on || props.check?.notice?.earliest_switch_on || ''
    sw.reason = ''; sw.special = false; sw.special_reason = ''; sw_error.value = null; sw_errors.value = {}
    switch_open.value = true
}
async function do_switch() {
    sw_error.value = null; sw_errors.value = {}
    if (!sw.date) { sw_errors.value = { switch_date: t('immo.error.IMMO_REQUIRED') }; return }
    if (sw.special && !sw.special_reason) { sw_errors.value = { special_notice_reason: t('immo.error.IMMO_REQUIRED') }; return }
    switching.value = true
    try {
        const r = await store.immoCall('switchSupplier', {
            contract_id: Number(props.contract_id), offer: { ...offer_sent, switch_date: sw.date }, switch_date: sw.date, reason: sw.reason || undefined,
            special_notice: sw.special, special_notice_reason: sw.special ? sw.special_reason : undefined,
        })
        switch_open.value = false
        emit('switched', r.new_contract_id)
    } catch (e) {
        sw_errors.value = store.fieldErrors(e)
        if (!Object.keys(sw_errors.value).length) sw_error.value = e
    } finally {
        switching.value = false
    }
}
</script>

<style scoped>
.tf-cmp { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.tf-cmp__privacy { margin-bottom: var(--oserp-gap); }
.tf-cmp__portals, .tf-cmp__blocked { list-style: none; padding: 0; margin: 0 0 var(--oserp-gap); display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
.tf-cmp__blocked { flex-direction: column; color: var(--oserp-text-muted); }
.tf-cmp__muted { color: var(--oserp-text-muted); margin: 0 0 var(--oserp-gap); }
.tf-cmp__actions { display: flex; align-items: center; flex-wrap: wrap; gap: var(--oserp-gap); margin-top: var(--oserp-gap); }
.tf-cmp__result { margin-top: var(--oserp-gap-lg); }
.tf-cmp__facts { display: grid; grid-template-columns: minmax(8rem, max-content) 1fr 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: var(--oserp-gap) 0 0; }
.tf-cmp__facts dt { color: var(--oserp-text-muted); }
.tf-cmp__facts dd { margin: 0; }
.tf-cmp__head { font-weight: var(--oserp-section-title-weight); }
</style>
