<!-- src/features/immo/components/finance/tax-speculation.vue -->
<!-- Spekulationsfrist (§ 23 EStG): je Erwerb eine Ampel mit dem Datum, ab dem ein Verkauf steuerfrei wäre; Gewinnschätzung bei Verkaufspreis -->
<template>
    <div class="u4-stack">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <div v-if="!rows.length && !loading" class="u4-empty"><v-icon size="x-large">mdi-timer-sand</v-icon><p>{{ t('immo.finance.spec.empty') }}</p></div>
        <ul class="u4-card-list">
            <li v-for="a in rows" :key="a.id" class="u4-card">
                <div class="u4-row">
                    <span class="u4-dot" :class="`u4-dot--${color(a.speculation)}`" />
                    <span class="u4-card__title u4-grow">{{ a.title || `#${a.id}` }}</span>
                    <span class="u4-muted u4-small">{{ t('immo.finance.spec.deed', { date: formatDate(a.deed_date) }) }}</span>
                </div>
                <p class="u4-small">{{ text(a.speculation) }}</p>
                <div class="u4-row">
                    <v-text-field v-model="sale[a.id]" type="number" min="0" density="compact" hide-details :label="t('immo.finance.spec.sale_price')" suffix="€" class="u4-grow" />
                    <v-btn size="small" variant="tonal" :disabled="!sale[a.id]" @click="estimate(a)">{{ t('immo.finance.spec.estimate') }}</v-btn>
                </div>
                <p v-if="est[a.id]" class="u4-small">
                    <template v-if="est[a.id].gain_estimate !== null && est[a.id].gain_estimate !== undefined">{{ t('immo.finance.spec.gain', { n: formatMoney(est[a.id].gain_estimate) }) }}</template>
                    <template v-else>{{ t('immo.finance.spec.no_gain') }}</template>
                    <template v-if="est[a.id].depreciation_deducted"> · {{ t('immo.finance.spec.dep_deducted', { n: formatMoney(est[a.id].depreciation_deducted) }) }}</template>
                </p>
            </li>
        </ul>
        <p class="u4-note u4-note--legal">{{ t('immo.finance.spec.legal') }} {{ t('immo.finance.tax.no_advice') }}</p>
    </div>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import { num } from './finance-util.js'
import './finance.css'

const props = defineProps({ owner_id: { type: Number, default: null } })
const { t } = useI18n()
const store = immoStore()

const acquisitions = ref([])
const loading = ref(false)
const error = ref(null)
const sale = reactive({})
const est = reactive({})

const rows = computed(() => acquisitions.value)
const color = s => (!s ? '' : s.own_use_exempt || !s.within_period ? 'green' : s.days_remaining < 365 ? 'yellow' : 'red')
function text(s) {
    if (!s) return t('immo.finance.spec.unknown')
    if (s.own_use_exempt) return t('immo.finance.spec.exempt')
    if (!s.within_period) return t('immo.finance.spec.free')
    return t('immo.finance.spec.within', { date: formatDate(s.free_from), days: s.days_remaining })
}
async function load() {
    loading.value = true
    error.value = null
    try { acquisitions.value = (await store.immoCall('getImmoAcquisitions', props.owner_id ? { owner_id: props.owner_id } : {})).acquisitions || [] } catch (e) { error.value = e } finally { loading.value = false }
}
async function estimate(a) {
    try { est[a.id] = await store.immoCall('getImmoSpeculationCheck', { acquisition_id: a.id, sale_price: num(sale[a.id]) }).then(r => r.speculation) } catch (e) { store.showError(e) }
}
watch(() => props.owner_id, load, { immediate: true })
</script>
