<!-- src/features/shop/components/shop-ebay-shipping-policies.vue -->
<!--
    Versandrichtlinie je Versandart eines eBay-Kanals (dev/shop-versand.md, W4):
    Artikel mit einer der Versandarten bekommen bei eBay deren Richtlinie statt
    der allgemeinen des Kanals. Die Auswahl kommt aus dem eBay-Konto
    (getEbaySellerSetup); ohne sie sind die Felder frei beschreibbar.

    Gespeichert wird verzögert nach jeder Änderung (saveEbayShippingPolicies).
-->
<template>
    <div v-if="zeilen.length" class="mt-2 mb-4">
        <div class="text-subtitle-2">{{ t('ShopView.ebay.setup.methodPolicies') }}</div>
        <div class="text-body-2 text-medium-emphasis mb-3">{{ t('ShopView.ebay.setup.methodPoliciesHint') }}</div>
        <template v-for="methode in zeilen" :key="methode.id">
            <v-select
                v-if="options.length"
                v-model="werte[methode.id]"
                :items="auswahl(werte[methode.id])"
                :label="methode.description"
                :placeholder="t('ShopView.ebay.setup.methodPoliciesDefault')"
                persistent-placeholder
                clearable
                variant="outlined"
                density="compact"
                hide-details
                class="feld mb-3"
            />
            <v-text-field
                v-else
                v-model="werte[methode.id]"
                :label="methode.description"
                :placeholder="t('ShopView.ebay.setup.methodPoliciesDefault')"
                persistent-placeholder
                clearable
                variant="outlined"
                density="compact"
                hide-details
                autocomplete="off"
                class="feld mb-3"
            />
        </template>
    </div>
</template>

<script setup>
import { computed, onBeforeUnmount, reactive, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { shopFehler } from '../composables/useShop.js'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    channelId: { type: Number, required: true },
    /** Versandarten (getShopChannels): id, description, active */
    methods: { type: Array, default: () => [] },
    /** Gespeicherte Richtlinien: Versandart => Richtlinie */
    policies: { type: Object, default: () => ({}) },
    /** Versandrichtlinien des eBay-Kontos (value, title); leer = nicht geladen */
    options: { type: Array, default: () => [] },
    /** Eben angelegte Richtlinien (Versandart => Richtlinie) — werden eingetragen und gespeichert */
    assign: { type: Object, default: () => ({}) },
})
/** Stand der Eingabe: Versandart => Richtlinie */
const emit = defineEmits(['change'])

const i18n = useI18n()
const { t } = i18n

const WAHR = [true, 't', 'true', '1', 1]
const werte = reactive({})
props.methods.forEach(m => { werte[m.id] = props.policies?.[m.id] || null })

/** Abgeschaltete Versandarten nur, wenn noch eine Richtlinie hinterlegt ist */
const zeilen = computed(() => props.methods.filter(m => WAHR.includes(m.active) || props.policies?.[m.id]))

/** Ein Wert, den das Konto nicht kennt, bleibt als solcher erkennbar */
function auswahl(wert) {
    return !wert || props.options.some(o => o.value === wert)
        ? props.options
        : [...props.options, { value: wert, title: t('ShopView.ebay.setup.sellerUnknown', { id: wert }) }]
}

function nutzdaten() {
    return Object.fromEntries(Object.entries(werte)
        .map(([id, wert]) => [id, String(wert || '').trim()])
        .filter(([, wert]) => wert !== ''))
}

let zuletzt = JSON.stringify(nutzdaten())
let timer = null

async function speichern() {
    const policies = nutzdaten()
    const stand = JSON.stringify(policies)
    if (stand === zuletzt) return
    try {
        const antwort = await axios.post('/api/shop/', { action: 'saveEbayShippingPolicies', channel_id: props.channelId, policies })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.channelConfig.settingsSaveError').text)
            return
        }
        zuletzt = stand
        toasts.success(t('ShopView.channelConfig.settingsSaved'))
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.channelConfig.settingsSaveError').text)
    }
}

watch(() => props.assign, neu => Object.assign(werte, neu))

watch(werte, () => {
    emit('change', nutzdaten())
    clearTimeout(timer)
    timer = setTimeout(() => {
        timer = null
        speichern()
    }, 800)
})

// Ausstehende Änderungen nicht verlieren, wenn die Karte zugeklappt wird
onBeforeUnmount(() => {
    if (timer) {
        clearTimeout(timer)
        speichern()
    }
})
</script>

<style scoped>
.feld { max-width: 40ch; }
</style>
