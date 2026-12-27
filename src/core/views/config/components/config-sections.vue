<!-- src/core/views/config/components/config-sections.vue -->
<!--
    Zeichnet die Abschnitte einer Seite der Firmenkonfiguration: je Abschnitt
    eine Karte mit den Feldern (config-field) und den eigenen Bausteinen
    (type "component" → BLOCKS).

    Auswahllisten, die nicht im Store stehen (WhatsApp-Vorlagen, Lagerplätze
    des Shops …), werden geladen, sobald ein Feld der Seite sie braucht.
-->
<template>
    <div class="config-sections">
        <div
            v-for="section in visibleSections"
            :key="section.name"
            :data-panel="section.name"
            class="config-sections__anchor"
        >
            <!-- Abschnitt, der seine Karte selbst mitbringt -->
            <template v-if="section.bare">
                <component :is="block(entry).is" v-for="entry in entriesOf(section)" :key="entry.name" v-bind="block(entry).props" />
            </template>

            <section-card v-else :title="t(section.label)" :icon="section.icon" plain>
                <template v-if="section.actionKey" #actions>
                    <v-btn size="small" variant="text" append-icon="mdi-open-in-new" :href="section.actionUrl" target="_blank" rel="noopener">
                        {{ t(section.actionKey) }}
                    </v-btn>
                </template>
                <p v-if="section.help" class="config-sections__help">{{ t(section.help) }}</p>
                <div class="config-sections__rows">
                    <template v-for="entry in entriesOf(section)" :key="entry.name">
                        <div
                            v-if="entry.type === 'component'"
                            :data-field-name="entry.name"
                            :class="{ 'config-sections__block': !BLOCKS[entry.component].rows }"
                        >
                            <component :is="block(entry).is" v-bind="block(entry).props" />
                        </div>
                        <config-field
                            v-else
                            :field="entry"
                            :values="valuesOf(entry)"
                            :sources="sources"
                            :secrets="secrets"
                            :context="context"
                            @add="addDeliveryTerm"
                        />
                    </template>
                </div>
            </section-card>
        </div>

        <shop-delivery-term-dialog v-if="deliveryTermField" v-model="deliveryTermOpen" @created="deliveryTermCreated" />
    </div>
</template>

<script setup>
import { computed, defineAsyncComponent, nextTick, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { oserpStore } from '@/core/stores/oserp.store.js'
import SectionCard from '@/core/components/layout/section-card.vue'
import ConfigField from './config-field.vue'
import ConfigLink from './config-link.vue'
import { isVisible } from '../configSections.js'
import { oeffentlicherRechnername } from '../tabs/publicHost.js'

const ShopDeliveryTermDialog = defineAsyncComponent(() => import('@/features/shop/components/shop-delivery-term.dialog.vue'))

const props = defineProps({
    /** Abschnitte dieser Seite (buildSections) */
    sections: { type: Array, required: true },
    /** Tabelle defaults */
    defaults: { type: Object, required: true },
    /** Tabelle defaults_oserp */
    crmDefaults: { type: Object, required: true },
    /** Geheimnisse: Schlüssel → hinterlegt ja/nein */
    secrets: { type: Object, default: () => ({}) },
    /** Zusatzangaben der Ansicht: recurringActive, extensions, toggleExtension */
    context: { type: Object, default: () => ({}) },
})

const { t, te } = useI18n()
const store = oserpStore()

const lazy = loader => defineAsyncComponent(loader)
const withCrm = () => ({ crmDefaults: props.crmDefaults })

/**
 * Eigene Bausteine, Schlüssel = component in der Feldliste
 *
 * props: was der Baustein bekommt; rows: er zeichnet selbst Einstellungszeilen
 * bzw. Listen bis an den Kartenrand und braucht keinen Innenabstand.
 */
const BLOCKS = {
    'company-logo': { is: lazy(() => import('./config-logo.vue')), props: withCrm },
    'hourly-rate': { is: lazy(() => import('./config-hourly-rate.vue')), props: () => ({ defaults: props.defaults, crmDefaults: props.crmDefaults }), rows: true },
    'printers': { is: lazy(() => import('./config-printers.vue')), rows: true },
    'print-templates': { is: lazy(() => import('./config-print-templates.vue')), props: () => ({ defaults: props.defaults }), rows: true },
    'extensions': { is: lazy(() => import('./config-extensions.vue')), props: () => ({ context: props.context }), rows: true },
    'service-contract': { is: lazy(() => import('@/core/components/license/service-contract-card.vue')) },
    'theme-palette': {
        is: lazy(() => import('@/core/components/theme/theme-palette-picker.vue')),
        props: () => ({
            modelValue: props.crmDefaults.theme_palette,
            'onUpdate:modelValue': value => { props.crmDefaults.theme_palette = value },
        }),
    },
    'cv-easymode': { is: lazy(() => import('../tabs/cv-easymode.config.vue')), props: withCrm },
    'whatsapp-templates': { is: lazy(() => import('../tabs/whatsapp-templates.config.vue')) },
    'whatsapp-profile-picture': { is: lazy(() => import('../tabs/whatsapp-profile-picture.config.vue')) },
    'email-autoconfig': { is: lazy(() => import('../tabs/email-autoconfig.config.vue')), props: withCrm },
    'email-maxsize': { is: lazy(() => import('../tabs/email-maxsize.config.vue')), props: withCrm },
    'email-accounts': { is: lazy(() => import('../tabs/email-accounts.config.vue')), rows: true },
    'sms-setup': { is: lazy(() => import('../tabs/sms-setup.config.vue')) },
    'phone-forwarding': { is: lazy(() => import('../tabs/phone-forwarding.config.vue')), rows: true },
    'phone-holidays': { is: lazy(() => import('../tabs/phone-holidays.config.vue')), props: withCrm },
    'phone-sip': { is: lazy(() => import('../tabs/phone-sip.config.vue')), rows: true },
    'sumup-reader-pairing': { is: lazy(() => import('../tabs/sumup-reader-pairing.config.vue')) },
    'eletter-status': { is: lazy(() => import('../tabs/eletter-status.config.vue')) },
    'beleg-quellen': { is: lazy(() => import('../tabs/beleg-quellen.config.vue')) },
    'parts-search': { is: lazy(() => import('../tabs/parts-search.config.vue')), props: withCrm },
    'whisper-glossary': { is: lazy(() => import('../tabs/whisper-glossary.config.vue')), props: withCrm, rows: true },
    'scan-inbox-status': { is: lazy(() => import('@/features/lxcars/components/scan-inbox-status.component.vue')), props: () => ({ werte: props.crmDefaults }) },
    'countries': { is: lazy(() => import('@/features/shop/components/shop-countries.config.vue')) },
    'sales-channels-link': { is: ConfigLink, props: () => ({ text: 'ShopView.channelConfig.movedHint', button: 'ShopView.channelConfig.open', icon: 'mdi-store-cog', to: { name: 'shop-channels' } }) },
    'ebay-channels-link': { is: ConfigLink, props: () => ({ text: 'crm_fields.ebayChannelsHint', button: 'ShopView.channelConfig.open', icon: 'mdi-store-cog', to: { name: 'shop-channels' } }) },
    'shipping-methods-link': { is: ConfigLink, props: () => ({ text: 'ShopView.shippingConfig.movedHint', button: 'ShopView.shippingConfig.open', icon: 'mdi-truck-delivery-outline', to: { name: 'shop-shipping' } }) },
}

function block(entry) {
    const definition = BLOCKS[entry.component]
    return { is: definition.is, props: definition.props?.() || {} }
}

const valuesOf = entry => entry.table === 'defaults' ? props.defaults : props.crmDefaults
const shown = entry => isVisible(entry, valuesOf(entry), store, props.context)

const visibleSections = computed(() => props.sections.filter(shown))

/** Sichtbare Felder; ein Abschnitt mit eigenem component besteht nur aus diesem Baustein */
function entriesOf(section) {
    return section.component ? [{ ...section, type: 'component' }] : section.fields.filter(shown)
}

// ── Auswahllisten, die nicht im Store stehen ─────────────────────────

const sources = reactive({})

const post = async (url, action) => {
    const { data } = await axios.post(url, { action })
    if (!data.success) throw new Error(data.text)
    return data.payload || {}
}

const deliveryTermItem = d => ({ value: String(d.id), title: d.description_long ? `${d.description} – ${d.description_long}` : d.description })

const LOADERS = {
    // Alle Vorlagen, nicht nur freigegebene: so lassen sie sich schon vor der Freigabe durch Meta zuordnen
    whatsapp_templates: async () => {
        const payload = await post('/api/whatsapp/', 'getWhatsAppTemplates')
        return payload.templates || (Array.isArray(payload) ? payload : [])
    },
    // Bundesländer für die Feiertage; der Eintrag mit leerem Wert steht für „automatisch aus der Postleitzahl"
    holidayRegions: async () => {
        const payload = await post('/api/oserp_config/', 'getHolidays')
        const regions = payload.regions || []
        const nameOf = region => te(`ConfigView.phoneHolidays.regions.${region.code}`) ? t(`ConfigView.phoneHolidays.regions.${region.code}`) : region.name
        const auto = regions.find(region => region.code === payload.region_auto)
        return [
            { value: '', title: auto ? t('ConfigView.phoneHolidays.regionAuto', { name: nameOf(auto) }) : t('ConfigView.phoneHolidays.regionAutoUnknown') },
            ...regions.map(region => ({ value: region.code, title: nameOf(region) })),
            { value: 'none', title: t('ConfigView.phoneHolidays.regionNone') },
        ]
    },
    // Lagerplätze für Verkäufe als „Lager – Platz"
    shopStockBins: async () => ((await post('/api/warehouse/', 'getWarehouseOptions')).results?.warehouses || [])
        .flatMap(w => (w.bins || []).map(b => ({ value: String(b.id), title: `${w.description} – ${b.description}` }))),
    // Ungültige Lieferbedingungen nur, wenn sie gerade gewählt sind
    shopDeliveryTerms: async () => {
        const chosen = String(props.crmDefaults.shop_dropshipping_delivery_term_id ?? '')
        return ((await post('/api/shop/', 'getShopDeliveryTimes')).delivery_terms || [])
            .filter(d => ![true, 't', 'true', '1', 1].includes(d.obsolete) || String(d.id) === chosen)
            .map(deliveryTermItem)
    },
    // Was dieser Server nicht schreiben kann, steht ausgegraut mit Grund da
    shopImageFormats: async () => {
        const { shopMediaApi } = await import('@/features/shop/composables/shopMediaApi.js')
        const { formats = [] } = await shopMediaApi.formats()
        return [
            { value: 'original', title: t('crm_fields.shopImageFormatOriginal') },
            ...formats.map(f => ({
                value: f.value,
                title: f.title,
                props: f.available ? undefined : { disabled: true, subtitle: t('crm_fields.shopImageFormatUnavailable') },
            })),
        ]
    },
}

const requested = new Set()

watch(() => props.sections, (sections) => {
    for (const { source } of sections.flatMap(s => s.fields)) {
        if (!LOADERS[source] || requested.has(source)) continue
        requested.add(source)
        LOADERS[source]()
            .then(list => { sources[source] = list })
            // Ohne Liste bleibt das Feld leer — der gespeicherte Wert gilt weiter
            .catch(e => console.warn(`Auswahlliste ${source} konnte nicht geladen werden:`, e))
    }
    if (sections.some(s => s.name === 'shop_ebay')) nextTick(suggestPublicHost)
}, { immediate: true })

/**
 * Leere „Öffentliche Adresse für eBay" mit der Adresse vorbelegen, unter der
 * OpensourceERP gerade läuft. Zählt als Änderung und wird gespeichert, sonst
 * stünde sie nur im Formular. Eine Adresse, die eBay nicht erreicht, wird
 * nicht vorgeschlagen.
 */
function suggestPublicHost() {
    if (String(props.crmDefaults.ebay_public_host ?? '').trim() !== '') return
    const host = oeffentlicherRechnername(window.location)
    if (host) props.crmDefaults.ebay_public_host = host
}

// ── Lieferbedingung direkt anlegen (Plus am Auswahlfeld) ─────────────

const deliveryTermField = ref('')
const deliveryTermOpen = ref(false)

function addDeliveryTerm(field) {
    deliveryTermField.value = field.name
    deliveryTermOpen.value = true
}

function deliveryTermCreated(term) {
    if (!term) return
    sources.shopDeliveryTerms = [...(sources.shopDeliveryTerms || []), deliveryTermItem(term)]
    props.crmDefaults[deliveryTermField.value] = String(term.id)
}
</script>

<style scoped>
.config-sections {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xl);
}

/* Abstand zu Kopfleiste und klebendem Seitenkopf beim Anspringen */
.config-sections__anchor {
    scroll-margin-top: calc(var(--v-layout-top, 0px) + 184px);
}

.config-sections__help {
    margin: 0;
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    font-size: 0.875rem;
    color: var(--oserp-text-muted);
    border-bottom: 1px solid var(--oserp-border-soft);
}

.config-sections__rows > * + * {
    border-top: 1px solid var(--oserp-border-soft);
}

.config-sections__block {
    padding: var(--oserp-gap-lg);
}

/* Eingebettete Karten: gleicher feiner Rahmen wie die Abschnittskarte */
.config-sections__block :deep(.v-card--variant-outlined) {
    border-color: var(--oserp-border);
    border-radius: var(--oserp-radius);
}
</style>
