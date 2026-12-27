<!-- src/features/shop/components/shop-ebay-policies.dialog.vue -->
<!--
    Standardrichtlinien im eBay-Konto anlegen (createEbayPolicies): Zahlung und
    Rücknahme, wenn sie dort fehlen, dazu Versandrichtlinien — allgemein und je
    Versandart. Zeilen ohne Versanddienst entfallen. Versanddienste und Fristen
    kommen von eBay für den Marktplatz des Kanals (getEbayPolicyOptions). Die
    Kanalkarte bekommt die neuen Richtlinien über created und speichert sie.
-->
<template>
    <v-dialog v-model="offen" max-width="600" scrollable :persistent="legtAn">
        <v-card>
            <v-card-title class="text-wrap">{{ t(`${P}.create`) }}</v-card-title>
            <v-card-text>
                <p class="text-body-2 mb-4">{{ t(`${P}.intro`) }}</p>
                <v-progress-linear v-if="laedt" indeterminate class="mb-4" />
                <v-alert v-if="fehler" type="warning" variant="tonal" density="compact" class="mb-4">{{ fehler }}</v-alert>

                <template v-if="fehlt('payment_policies')">
                    <div class="text-subtitle-2">{{ t('crm_fields.ebayPaymentPolicy') }}</div>
                    <v-switch v-model="form.immediate_pay" :label="t(`${P}.immediatePay`)" color="primary" density="compact" hide-details class="mb-4" />
                </template>

                <template v-if="fehlt('return_policies')">
                    <div class="text-subtitle-2 mb-2">{{ t('crm_fields.ebayReturnPolicy') }}</div>
                    <v-row density="compact" class="mb-2">
                        <v-col cols="12" sm="6">
                            <v-select v-model="form.return_days" :items="angebot.return_days" :label="t(`${P}.returnDays`)" v-bind="FELD" />
                        </v-col>
                        <v-col cols="12" sm="6">
                            <v-select v-model="form.return_payer" :items="zahler" :label="t(`${P}.returnPayer`)" v-bind="FELD" />
                        </v-col>
                    </v-row>
                </template>

                <template v-if="rows.length">
                    <div class="text-subtitle-2">{{ t('crm_fields.ebayFulfillmentPolicy') }}</div>
                    <v-alert v-if="!laedt && !angebot.services.length" type="info" variant="tonal" density="compact" class="mt-2">{{ t(`${P}.noServices`) }}</v-alert>
                    <template v-else>
                        <div class="text-body-2 text-medium-emphasis mb-3">{{ t(`${P}.shippingHint`) }}</div>
                        <div v-for="zeile in rows" :key="zeile.id" class="mb-4">
                            <div class="text-body-2 font-weight-medium mb-2">{{ zeile.id ? zeile.description : t(`${P}.general`) }}</div>
                            <v-row density="compact">
                                <v-col cols="12">
                                    <v-autocomplete v-model="versand[zeile.id].service" :items="dienste" :label="t(`${P}.service`)" :hint="t(`${P}.serviceHint`, { count: angebot.services.length })" persistent-hint :menu-props="{ maxHeight: 320, class: 'oserp-scroll-menu' }" :list-props="{ density: 'compact' }" clearable v-bind="FELD" />
                                </v-col>
                                <template v-if="versand[zeile.id].service">
                                    <v-col cols="12" sm="6">
                                        <v-text-field v-model="versand[zeile.id].cost" type="number" min="0" step="0.01" :label="t(`${P}.cost`)" :suffix="angebot.currency" :hint="t(`${P}.costHint`)" persistent-hint v-bind="FELD" />
                                    </v-col>
                                    <v-col cols="12" sm="6">
                                        <v-select v-model="versand[zeile.id].handling_days" :items="angebot.handling_days" :label="t(`${P}.handlingDays`)" v-bind="FELD" />
                                    </v-col>
                                    <v-col cols="12">
                                        <v-switch v-model="versand[zeile.id].local_pickup" :label="t(`${P}.localPickup`)" color="primary" density="compact" hide-details />
                                    </v-col>
                                </template>
                            </v-row>
                        </div>
                    </template>
                </template>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" :disabled="legtAn" @click="offen = false">{{ t('ShopView.common.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" :loading="legtAn" :disabled="laedt || !vollstaendig" @click="anlegen">{{ t(`${P}.submit`) }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { shopFehler } from '../composables/useShop.js'

const P = 'ShopView.ebay.setup.standardPolicies'
const FELD = { variant: 'outlined', density: 'compact', hideDetails: 'auto' }

const props = defineProps({
    channelId: { type: Number, required: true },
    /** Im eBay-Konto fehlende Arten: payment_policies, return_policies */
    missing: { type: Array, default: () => [] },
    /** Versand ohne Richtlinie im Kanal: Versandarten (id, description), id 0 = die allgemeine */
    rows: { type: Array, default: () => [] },
})
/** created(Liste aus list, method_id, value, title): angelegt, auch wenn eBay einen Teil ablehnt */
const emit = defineEmits(['created'])
const offen = defineModel({ type: Boolean, default: false })

const i18n = useI18n()
const { t } = i18n

const laedt = ref(false)
const legtAn = ref(false)
const fehler = ref('')
/** Fristen, falls eBay keine nennt: laut eBay in fast allen Kategorien zulässig */
const angebot = reactive({ services: [], handling_days: [1, 2, 3], return_days: [30, 60], currency: '' })
const form = reactive({ immediate_pay: true, return_days: 30, return_payer: 'BUYER' })
/** Eingaben je Versandzeile: id => service, cost, handling_days, local_pickup */
const versand = reactive({})
watch(() => props.rows, zeilen => zeilen.forEach(z => { versand[z.id] ??= { service: null, cost: '', handling_days: 2, local_pickup: false } }), { immediate: true })

const zahler = computed(() => [
    { value: 'BUYER', title: t(`${P}.buyer`) },
    { value: 'SELLER', title: t(`${P}.seller`) },
])

const fehlt = liste => props.missing.includes(liste)
/** Versanddienste unter Überschriften nach den Gruppen von eBay, das Ausland zuletzt */
const dienste = computed(() => ['STANDARD', 'ECONOMY', 'EXPEDITED', 'OTHER'].flatMap(gruppe => {
    const eintraege = angebot.services.filter(s => s.category === gruppe)
    return eintraege.length ? [{ type: 'subheader', title: t(`${P}.serviceGroup.${gruppe}`) }, ...eintraege] : []
}))
/** Nur Zeilen mit Versanddienst werden angelegt */
const gewaehlt = computed(() => props.rows.filter(z => versand[z.id]?.service).map(z => ({ method_id: z.id, ...versand[z.id] })))
const vollstaendig = computed(() => gewaehlt.value.every(z => z.cost !== '' && z.cost !== null && Number(z.cost) >= 0)
    && (gewaehlt.value.length > 0 || fehlt('payment_policies') || fehlt('return_policies')))

async function aufruf(daten) {
    try {
        const antwort = await axios.post('/api/shop/', { channel_id: props.channelId, ...daten })
        if (antwort.data?.success) return antwort.data.payload
        fehler.value = shopFehler(antwort.data, i18n, 'ShopView.errors.EBAY_API_ERROR').text
    } catch (e) {
        fehler.value = shopFehler(e?.response?.data, i18n, 'ShopView.errors.EBAY_API_ERROR').text
    }
    return null
}

/** Vorgabe behalten, wenn eBay sie zulässt, sonst der nächste zulässige Wert */
const passend = (liste, wert) => liste.includes(wert) ? wert : liste.find(n => n >= wert) ?? liste.at(-1)

watch(offen, async auf => {
    if (!auf) return
    fehler.value = ''
    if (!fehlt('return_policies') && !props.rows.length) return
    laedt.value = true
    const neu = await aufruf({ action: 'getEbayPolicyOptions' })
    laedt.value = false
    if (!neu) return
    angebot.services = neu.services || []
    angebot.currency = neu.currency || ''
    if (neu.handling_days?.length) angebot.handling_days = neu.handling_days
    if (neu.return_days?.length) angebot.return_days = neu.return_days
    form.return_days = passend(angebot.return_days, form.return_days)
    Object.values(versand).forEach(z => {
        z.handling_days = passend(angebot.handling_days, z.handling_days)
        if (!angebot.services.some(s => s.value === z.service)) z.service = null
    })
}, { immediate: true })

async function anlegen() {
    legtAn.value = true
    fehler.value = ''
    const ergebnis = await aufruf({
        action: 'createEbayPolicies',
        ...form,
        shipping: gewaehlt.value.map(z => ({ ...z, cost: Number(z.cost) })),
    })
    legtAn.value = false
    if (!ergebnis) return
    if (ergebnis.created?.length) emit('created', ergebnis.created)
    if (ergebnis.errors?.length) fehler.value = `${t('ShopView.errors.EBAY_API_ERROR')} (${ergebnis.errors.join(' | ')})`
    else offen.value = false
}
</script>
