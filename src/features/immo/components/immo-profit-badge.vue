<!-- src/features/immo/components/immo-profit-badge.vue -->
<!--
    Gewinn-Anzeige (A17). Ruft getImmoProfitBadge (Fachpaket Zahlungen/Hauptbuch); ist die Funktion
    noch nicht verfügbar, fehlt der Eigentümer oder fehlt das Recht ledger.view_profit, zeigt sie
    einen Leerzustand statt eines Fehlers.

    Props: compact (kleine Form für die Kopfzeile)
-->
<template>
    <v-tooltip location="bottom" :text="tooltip">
        <template #activator="{ props: tip }">
            <v-chip v-if="compact" v-bind="tip" size="small" :prepend-icon="icon" :color="color" variant="tonal" class="immo-badge" @click="openCockpit">
                {{ headline }}
            </v-chip>
            <div v-else v-bind="tip" class="immo-badge-card" role="link" tabindex="0" @click="openCockpit" @keydown.enter="openCockpit">
                <v-icon :color="color" size="x-large">{{ icon }}</v-icon>
                <div class="immo-badge-card__value">{{ headline }}</div>
                <div class="immo-badge-card__hint">{{ tooltip }}</div>
                <div v-if="forecast_text" class="immo-badge-card__hint">{{ forecast_text }}</div>
                <v-btn variant="text" size="small" prepend-icon="mdi-refresh" :loading="state === 'loading'" @click.stop="refresh">{{ t('immo.refresh') }}</v-btn>
            </div>
        </template>
    </v-tooltip>
</template>

<script setup>
import { computed, onMounted, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import { immoStore } from '../stores/immo.store.js'
import { formatMoney } from '../composables/useImmoFormat.js'

defineProps({ compact: Boolean })
const { t } = useI18n()
const store = immoStore()
const router = useRouter()

const state = computed(() => store.profit_badge.state)
const data = computed(() => store.profit_badge.data)

// Der Rückgabewert gehört dem Fachpaket: bekannte Namen der Ergebniszahl suchen
function findAmount(obj, depth = 0) {
    if (!obj || typeof obj !== 'object' || depth > 2) return null
    for (const key of ['profit', 'result', 'net_result', 'surplus', 'gain', 'amount', 'total', 'value']) {
        if (typeof obj[key] === 'number' || (typeof obj[key] === 'string' && obj[key] !== '' && !isNaN(Number(obj[key])))) return Number(obj[key])
    }
    for (const v of Object.values(obj)) {
        const found = findAmount(v, depth + 1)
        if (found !== null) return found
    }
    return null
}
const amount = computed(() => findAmount(data.value))

const headline = computed(() => {
    if (state.value === 'ready' && amount.value !== null) return formatMoney(amount.value)
    if (state.value === 'loading') return t('immo.badge.loading')
    return t('immo.badge.title') + ': –'
})
const tooltip = computed(() => {
    if (state.value === 'ready') return amount.value === null ? t('immo.badge.no_number') : [t('immo.badge.year', { year: new Date().getFullYear() }), light.value ? t(`immo.money.badge.${light.value}`) : '', forecast_text.value, t('immo.money.badge.open')].filter(Boolean).join(' · ')
    if (state.value === 'no_owner') return t('immo.badge.no_owner')
    if (state.value === 'empty') return t('immo.badge.not_available')
    if (state.value === 'error') return store.errorText(store.profit_badge.error)
    return t('immo.badge.title')
})
// Ampel aus der Datenbank (traffic_light: green | amber | red); ohne Ampel Vorzeichen des Ergebnisses
const light = computed(() => (state.value === 'ready' ? data.value?.traffic_light || null : null))
const icon = computed(() => amount.value !== null && amount.value < 0 ? 'mdi-trending-down' : 'mdi-trending-up')
const color = computed(() => {
    if (state.value !== 'ready' || amount.value === null) return undefined
    if (light.value) return { green: 'success', amber: 'warning', red: 'error' }[light.value]
    return amount.value < 0 ? 'error' : 'success'
})
// Prognose bis Jahresende: Ist plus erwartete Einnahmen minus erwartete Ausgaben
const forecast_amount = computed(() => {
    const f = data.value?.forecast
    if (!f || amount.value === null) return null
    return amount.value + Number(f.expected_income || 0) - Number(f.expected_expense || 0)
})
const forecast_text = computed(() => (forecast_amount.value === null ? '' : t('immo.money.badge.forecast') + ': ' + formatMoney(forecast_amount.value)))
function openCockpit() { router.push({ name: 'immo-money' }) }

function refresh() { store.loadProfitBadge(true) }
onMounted(() => { if (state.value === 'idle') store.loadProfitBadge() })
watch(() => store.owner_id, () => store.loadProfitBadge(true))
</script>

<style scoped>
.immo-badge, .immo-badge-card { cursor: pointer; }
.immo-badge-card { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-xs); text-align: center; }
.immo-badge-card__value { font-size: var(--oserp-title-size); font-weight: var(--oserp-title-weight); }
.immo-badge-card__hint { color: var(--oserp-text-muted); font-size: 0.875rem; }
</style>
