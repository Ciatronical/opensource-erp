<!-- src/features/shop/components/shop-channels.config.vue -->
<!--
    Verkaufskanäle — eigene Ansicht im Shop-Menü (views/shop.channels.vue),
    früher Teil der Firmenkonfiguration (Reiter Shop);
    dev/shop-verkaufskanaele.md, Schritt 3.

    Je Kanal die Vorgaben für alle Artikel ohne eigenen Aufschlag: Aufschlag
    in Prozent oder als fester Betrag, Rundung des Bruttopreises auf ,99.

    Die Kanäle liegen in sales_channel_shop, nicht in defaults_oserp. Die
    Karte lädt und speichert deshalb selbst über die Shop-API, verzögert nach
    jeder Änderung.

    Mindestens ein Kanal bleibt eingeschaltet (V8) — solange es nur den
    HugoShop gibt, ist er gesperrt. Ändert sich sein Preis, legt das Backend
    den Auftrag an, alle Produktseiten neu zu schreiben (V9).

    Mehrere Kanäle je Art (dev/shop-mehrere-kanaele.md, Schritt 5): Jede Karte
    ist eine Instanz mit eigenem Namen und eigenen Einstellungen (Webseite,
    Shop-Schlüssel, PayPal, eBay-Zugang …) im aufklappbaren Bereich
    darunter (shop-channel-settings.vue). Unter den Karten lassen sich Kanäle
    anlegen; löschen lässt sich ein abgeschalteter Kanal ohne Belege (M5).
-->
<template>
    <div>
        <!-- Eigene Überschrift nur, wenn die Seite keine trägt -->
        <v-row v-if="mitUeberschrift" class="mt-6 mb-2">
            <v-col cols="12">
                <h3 class="text-h6 text-primary">{{ t('ShopView.channelConfig.title') }}</h3>
                <v-divider class="mt-2" />
            </v-col>
        </v-row>

        <div class="text-body-2 text-medium-emphasis mb-3">{{ t('ShopView.channelConfig.intro') }}</div>

        <v-alert v-if="fehler" type="error" variant="tonal" density="compact" class="mb-3">{{ fehler }}</v-alert>
        <div v-else-if="laedt" class="d-flex align-center pa-2">
            <v-progress-circular indeterminate size="20" width="2" class="mr-2" />
        </div>

        <!-- Kanal anlegen: eine weitere Instanz einer Art, abgeschaltet — oben, vor
             den vorhandenen Kanälen -->
        <v-card v-if="!laedt && !fehler && arten.length" id="kanal-neu" variant="outlined" class="my-3 kanal-karte">
            <v-card-text class="d-flex flex-wrap align-center ga-2">
                <span class="text-body-2 mr-2">{{ t('ShopView.channelConfig.newChannel') }}</span>
                <v-select
                    v-model="neu.type"
                    :items="artAuswahl"
                    :label="t('ShopView.channelConfig.newChannelType')"
                    variant="outlined"
                    density="compact"
                    hide-details
                    style="max-width: 20ch"
                />
                <v-text-field
                    v-model="neu.name"
                    :label="t('ShopView.channelConfig.name')"
                    variant="outlined"
                    density="compact"
                    hide-details
                    autocomplete="off"
                    style="max-width: 40ch"
                    @keyup.enter="anlegen"
                />
                <v-btn
                    color="primary"
                    variant="tonal"
                    prepend-icon="mdi-plus"
                    :disabled="!neu.type || !neu.name.trim()"
                    :loading="legtAn"
                    @click="anlegen"
                >
                    {{ t('ShopView.channelConfig.create') }}
                </v-btn>
            </v-card-text>
        </v-card>

        <v-card
            v-for="kanal in kanaele"
            :id="`kanal-${kanal.channel_id}`"
            :key="kanal.channel_id"
            variant="outlined"
            class="my-3 kanal-karte"
        >
            <v-card-item>
                <template #prepend>
                    <v-icon :icon="kanalIcon(kanal.type)" />
                </template>
                <v-card-title class="text-subtitle-1 d-flex align-center">
                    {{ kanal.name || artName(kanal.type) }}
                    <v-chip size="x-small" variant="outlined" class="ml-2">{{ artName(kanal.type) }}</v-chip>
                    <v-chip size="x-small" variant="flat" class="ml-2" :color="kanal.active ? 'success' : 'grey'">
                        {{ t('ShopView.channelConfig.parts', { anzahl: kanal.parts }) }}
                    </v-chip>
                    <v-spacer />
                    <v-progress-circular v-if="speichert[kanal.channel_id]" indeterminate size="16" width="2" />
                    <!-- Löschen (M5): nur abgeschaltet, ohne offene Aufträge und Belege -->
                    <v-btn
                        v-if="kanal.deletable"
                        icon="mdi-delete-outline"
                        variant="text"
                        size="small"
                        color="error"
                        :title="t('ShopView.channelConfig.delete')"
                        @click="loeschenFragen(kanal)"
                    />
                </v-card-title>
            </v-card-item>

            <!-- Abgeschaltet, aber nicht löschbar: warum (offene Aufträge, Belege) -->
            <v-alert
                v-if="!kanal.active && !kanal.deletable && loeschHindernisse(kanal).length"
                type="info"
                variant="tonal"
                density="compact"
                class="mx-4 mb-2"
            >
                {{ t('ShopView.channelConfig.notDeletable') }}
                {{ loeschHindernisse(kanal).join(', ') }}
                <div v-if="kanal.delete_blockers.open_jobs > 0" class="text-caption mt-1">
                    {{ t('ShopView.channelConfig.notDeletableJobsHint') }}
                </div>
            </v-alert>

            <v-card-text class="pt-4">
                <!-- HugoShop: die Webseite des Kundenportals, auf der er läuft
                     (dev/kundenportal.md) — Zugang, Adresse und HugoCMS stehen dort -->
                <v-row v-if="kanal.type === 'hugoshop'" dense class="mb-2">
                    <v-col cols="12" sm="8" md="6" class="py-1">
                        <v-select
                            v-model="kanal.website_id"
                            :items="webseitenAuswahl"
                            :label="t('ShopView.channelConfig.website')"
                            :hint="t('ShopView.channelConfig.websiteHint')"
                            persistent-hint
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                        />
                    </v-col>
                    <v-col cols="12" sm="4" md="6" class="py-1 d-flex align-center">
                        <v-btn variant="text" size="small" prepend-icon="mdi-web" @click="router.push({ name: 'client-defaults', query: { tab: 'portal' } })">
                            {{ t('ShopView.channelConfig.websitesOpen') }}
                        </v-btn>
                    </v-col>
                </v-row>

                <v-row dense>
                    <v-col cols="12" sm="6" md="4" class="py-1">
                        <v-text-field
                            v-model="kanal.name"
                            :label="t('ShopView.channelConfig.name')"
                            :rules="[wert => !!String(wert || '').trim() || t('ShopView.channelConfig.nameRequired')]"
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                            autocomplete="off"
                        />
                    </v-col>
                </v-row>

                <v-switch
                    v-model="kanal.active"
                    :label="t('ShopView.channelConfig.active')"
                    :disabled="letzterAktiver(kanal)"
                    :hint="letzterAktiver(kanal) ? t('ShopView.channelConfig.activeLast') : ''"
                    persistent-hint
                    color="primary"
                    density="compact"
                    class="mb-2 pt-2"
                />
                <!-- M3: neue Shop-Artikel automatisch in diesen Kanal aufnehmen -->
                <v-switch
                    v-model="kanal.auto_add_parts"
                    :label="t('ShopView.channelConfig.autoAddParts')"
                    :hint="t('ShopView.channelConfig.autoAddPartsHint')"
                    persistent-hint
                    color="primary"
                    density="compact"
                    class="mb-2"
                />

                <v-row dense>
                    <v-col cols="12" sm="6" md="4" class="pt-5 pb-1">
                        <v-select
                            v-model="kanal.markup_type"
                            :items="aufschlagArten"
                            :label="t('ShopView.partCard.markup')"
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                        />
                    </v-col>
                    <v-col v-if="kanal.markup_type !== 'none'" cols="12" sm="6" md="4" class="py-1">
                        <v-text-field
                            persistent-placeholder
                            v-model.number="kanal.markup_value"
                            type="number"
                            step="0.01"
                            :label="t('ShopView.partCard.markupValue')"
                            :suffix="kanal.markup_type === 'percent' ? '%' : waehrung"
                            :hint="kanal.markup_type === 'amount' ? betragHinweis : ''"
                            :rules="[wertPruefen(kanal)]"
                            persistent-hint
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                            autocomplete="off"
                        />
                    </v-col>
                </v-row>

                <v-checkbox
                    v-model="kanal.round_99"
                    :label="t('ShopView.channelConfig.round99')"
                    :hint="t('ShopView.channelConfig.round99Hint')"
                    persistent-hint
                    color="primary"
                    density="compact"
                    class="mt-2"
                />
                <v-alert
                    v-if="kanal.round_99 && !bruttoPreise"
                    type="warning"
                    variant="tonal"
                    density="compact"
                    class="mt-2"
                >
                    {{ t('ShopView.channelConfig.round99NetWarning') }}
                </v-alert>

                <!-- Freigrenze (dev/shop-versand.md, Entscheidung 4). eBay
                     rechnet den Versand selbst (W4) — dort ohne Wirkung -->
                <v-row v-if="kanal.type !== 'ebay'" dense class="mt-2">
                    <v-col cols="12" sm="6" md="4" class="py-1">
                        <v-text-field
                            persistent-placeholder
                            v-model="kanal.free_shipping_from"
                            type="number"
                            step="0.01"
                            min="0"
                            :label="t('ShopView.channelConfig.freeShippingFrom')"
                            :hint="t('ShopView.channelConfig.freeShippingFromHint')"
                            :suffix="waehrung"
                            :rules="[freigrenzePruefen]"
                            persistent-hint
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                            autocomplete="off"
                        />
                    </v-col>
                    <!-- Lieferländer (dev/shop-versand.md, Schritt 7): leer = alle -->
                    <v-col cols="12" sm="6" md="8" class="py-1">
                        <v-autocomplete
                            v-model="kanal.countries"
                            :items="landAuswahl"
                            :label="t('ShopView.channelConfig.countries')"
                            :hint="t('ShopView.channelConfig.countriesHint')"
                            persistent-hint
                            multiple
                            chips
                            closable-chips
                            clearable
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                        />
                    </v-col>
                </v-row>

                <!-- eBay: Lieferbedingungen mit einer Lieferzeit, die eBay nicht
                     abbilden kann (W11) — solche Artikel werden dort nicht angeboten -->
                <v-row v-if="kanal.type === 'ebay'" dense class="mt-2">
                    <v-col cols="12" md="8" class="py-1">
                        <v-autocomplete
                            v-model="kanal.excluded_delivery_terms"
                            :items="lieferbedingungAuswahl"
                            :label="t('ShopView.channelConfig.excludedDeliveryTerms')"
                            :hint="t('ShopView.channelConfig.excludedDeliveryTermsHint')"
                            persistent-hint
                            multiple
                            chips
                            closable-chips
                            clearable
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                        />
                    </v-col>
                </v-row>

                <!-- Vorgaben für die Lieferzeit (Dropshipping und Lieferzeiten,
                     2026-11-13): gelten für Artikel ohne eigene Lieferbedingung —
                     die für Lagerware bei eigenem Bestand, die für
                     Dropshipping-Artikel ohne. Kleinanzeigen kennt keine -->
                <v-row v-if="kanal.type !== 'kleinanzeigen'" dense class="mt-2">
                    <v-col v-for="feld in lieferzeitFelder" :key="feld.name" cols="12" md="6" class="py-1">
                        <v-autocomplete
                            v-model="kanal[feld.name]"
                            :items="lieferzeitAuswahl(kanal[feld.name])"
                            :label="t(feld.label)"
                            :hint="t(feld.hint)"
                            persistent-hint
                            clearable
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                        >
                            <template #append>
                                <v-btn
                                    icon="mdi-plus"
                                    size="small"
                                    variant="text"
                                    :title="t('ShopView.deliveryTerm.add')"
                                    :aria-label="t('ShopView.deliveryTerm.add')"
                                    @click="lieferbedingungNeu(kanal, feld.name)"
                                />
                            </template>
                        </v-autocomplete>
                    </v-col>
                </v-row>

                <!-- Einstellungen der Instanz: erst beim Aufklappen geladen -->
                <v-expansion-panels v-model="einstellungenOffen[kanal.channel_id]" variant="accordion" color="grey-lighten-3" class="mt-4">
                    <v-expansion-panel>
                        <v-expansion-panel-title>
                            <v-icon start size="small">mdi-cog-outline</v-icon>
                            {{ t('ShopView.channelConfig.settings', { name: kanal.name || artName(kanal.type) }) }}
                        </v-expansion-panel-title>
                        <v-expansion-panel-text>
                            <ShopChannelSettings
                                :channel-id="kanal.channel_id"
                                :type="kanal.type"
                                :settings="kanal.settings"
                                :secrets-set="kanal.secrets_set"
                                :secrets="secrets[kanal.channel_id] || {}"
                                :secrets-visible="istAdmin"
                                :quellen="quellen"
                                :backend-url-vorschlag="backendUrlVorschlag"
                                :ebay-accept-url="ebayAcceptUrl"
                                :shipping-methods="versandarten"
                                @kleinanzeigen-categories="ladeKleinanzeigenKategorien"
                            />
                        </v-expansion-panel-text>
                    </v-expansion-panel>
                </v-expansion-panels>
            </v-card-text>
        </v-card>

        <v-dialog v-model="loeschDialog" max-width="480">
            <v-card>
                <v-card-title>{{ t('ShopView.channelConfig.delete') }}</v-card-title>
                <v-card-text>{{ t('ShopView.channelConfig.deleteConfirm', { name: zuLoeschen?.name || '' }) }}</v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="loeschDialog = false">{{ t('ShopView.channelConfig.cancel') }}</v-btn>
                    <v-btn color="error" variant="tonal" :loading="loescht" @click="loeschen">
                        {{ t('ShopView.channelConfig.delete') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <ShopDeliveryTermDialog v-model="lieferbedingungDialog" @created="lieferbedingungAngelegt" />
    </div>
</template>

<script setup>
import { ref, reactive, computed, watch, onMounted, onBeforeUnmount, nextTick } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { shopFehler } from '../composables/useShop.js'
import { shopMediaApi } from '../composables/shopMediaApi.js'
import ShopChannelSettings from './shop-channel-settings.vue'
import ShopDeliveryTermDialog from './shop-delivery-term.dialog.vue'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    /**
     * shop_tax_included aus einem Formular — gilt sofort, auch vor dem
     * Speichern; null = der gespeicherte Wert aus getShopChannels
     */
    taxIncluded: { type: [Boolean, String, Number], default: null },
    /** Überschrift „Verkaufskanäle" zeigen — in der eigenen Ansicht trägt sie die Seite */
    mitUeberschrift: { type: Boolean, default: true },
    /** Kanal, der nach dem Laden geöffnet und angesprungen wird (Kennzahlen der Übersicht) */
    fokus: { type: Number, default: 0 },
    /** Kanalart, die beim Anlegen vorgewählt ist (hugoshop, ebay, …); leer oder unbekannt = Vorgabe */
    neueArt: { type: String, default: '' },
})

/** Aufgeklappte Einstellungen je Kanal (channel_id → 0 = offen) */
const einstellungenOffen = ref({})

const i18n = useI18n()
const { t, te } = i18n
const oserp = oserpStore()
const router = useRouter()

const kanaele = ref([])
/** Systemadministrator: bekommt die Geheimnisse der Kanäle (getShopChannelSecrets) in die Felder */
const istAdmin = computed(() => oserp.isAdmin())
/** Geheimnisse je Kanal (channel_id → Schlüssel → Wert), nur für Systemadministratoren geladen */
const secrets = ref({})
/** Vorschlag für die Adresse des Shop-Zugangs (getShopChannels) — belegt ein leeres Feld vor */
const backendUrlVorschlag = ref('')
/** Rücksprungadresse für eBay; leer, solange die öffentliche Adresse fehlt */
const ebayAcceptUrl = ref('')
/** Versandarten — je eBay-Kanal mit eigener Versandrichtlinie */
const versandarten = ref([])
/** Webseiten des Kundenportals (getShopChannels: websites) — Auswahl je HugoShop */
const webseiten = ref([])
const webseitenAuswahl = computed(() => [
    { value: 0, title: t('ShopView.channelConfig.websiteNone') },
    ...webseiten.value.map(w => ({ value: Number(w.id), title: w.base_url ? `${w.name} (${w.base_url})` : w.name })),
])

/** Auswahllisten aus getShopChannels */
const alleLaender = ref([])
const lieferbedingungen = ref([])
const laedt = ref(false)
const fehler = ref('')
const speichert = ref({})

/** Brutto-Verkaufspreise: aus dem Formular, sonst aus der Antwort des Backends */
const ausBackend = ref(false)
const WAHR = [true, 't', 'true', '1', 1]
const bruttoPreise = computed(() => (props.taxIncluded === null ? ausBackend.value : WAHR.includes(props.taxIncluded)))

const waehrung = computed(() => oserp.getClientDefaultValue('shop_standard_currency', 'EUR') || 'EUR')
const betragHinweis = computed(() =>
    t(bruttoPreise.value ? 'ShopView.partCard.markupAmountGross' : 'ShopView.partCard.markupAmountNet'))

const aufschlagArten = computed(() => [
    { value: 'none', title: t('ShopView.partCard.markupNone') },
    { value: 'percent', title: t('ShopView.partCard.markupPercent') },
    { value: 'amount', title: t('ShopView.partCard.markupAmount') },
])

const KANAL_ICONS = { hugoshop: 'mdi-storefront', ebay: 'mdi-shopping', amazon: 'mdi-package-variant' }
const kanalIcon = typ => KANAL_ICONS[typ] || 'mdi-store'
/** Bezeichnung der Art (HugoShop, eBay) — der Kanal selbst trägt seinen Namen */
const artName = typ => (te(`ShopView.channels.${typ}`) ? t(`ShopView.channels.${typ}`) : typ)

/** Arten, von denen sich Kanäle anlegen lassen (getShopChannels) */
const arten = ref([])
const artAuswahl = computed(() => arten.value.map(art => ({ value: art, title: artName(art) })))

/** Vorlagensätze der HugoShops und Kategoriebaum von Kleinanzeigen — einmal geladen */
const quellen = ref({ shopTemplateSets: [], kleinanzeigenCategories: [], ebayImageFormats: [], kleinanzeigenImageFormats: [] })

/** Der letzte eingeschaltete Kanal lässt sich nicht abschalten (V8) */
const letzterAktiver = kanal => kanal.active && kanaele.value.filter(k => k.active).length === 1

const landAnzeige = computed(() => {
    try {
        return new Intl.DisplayNames([i18n.locale.value], { type: 'region' })
    } catch {
        return null
    }
})
const landAuswahl = computed(() => alleLaender.value
    .map(code => ({ value: code, title: `${landAnzeige.value?.of(code) || code} (${code})` }))
    .sort((a, b) => a.title.localeCompare(b.title, i18n.locale.value)))
const lieferbedingungAuswahl = computed(() => lieferbedingungen.value.map(d => ({
    value: Number(d.id),
    title: d.description_long ? `${d.description} – ${d.description_long}` : d.description,
})))

/** Vorgaben für die Lieferzeit je Kanal (sales_channel_shop.settings) */
const lieferzeitFelder = [
    { name: 'delivery_term_stock_id', label: 'ShopView.channelConfig.deliveryTermStock', hint: 'ShopView.channelConfig.deliveryTermStockHint' },
    { name: 'delivery_term_dropshipping_id', label: 'ShopView.channelConfig.deliveryTermDropshipping', hint: 'ShopView.channelConfig.deliveryTermDropshippingHint' },
]
/** Lieferbedingung direkt anlegen: der Dialog merkt sich Kanal und Feld, für die sie gedacht ist */
const lieferbedingungDialog = ref(false)
let lieferbedingungZiel = null
function lieferbedingungNeu(kanal, feld) {
    lieferbedingungZiel = { kanal, feld }
    lieferbedingungDialog.value = true
}
function lieferbedingungAngelegt(lieferbedingung) {
    if (!lieferbedingung) return
    lieferbedingungen.value.push(lieferbedingung)
    if (lieferbedingungZiel) lieferbedingungZiel.kanal[lieferbedingungZiel.feld] = Number(lieferbedingung.id)
    lieferbedingungZiel = null
}

/** Ungültige Lieferbedingungen nur, wenn sie gerade gewählt ist */
const lieferzeitAuswahl = gewaehlt => lieferbedingungen.value
    .filter(d => !WAHR.includes(d.obsolete) || Number(d.id) === Number(gewaehlt))
    .map(d => ({
        value: Number(d.id),
        title: d.description_long ? `${d.description} – ${d.description_long}` : d.description,
    }))

/** Leer heißt „keine Freigrenze"; sonst ein Betrag ab 0 */
const freigrenzeWert = wert => (wert === '' || wert === null || wert === undefined ? null : Number(wert))
function freigrenzePruefen(wert) {
    const zahl = freigrenzeWert(wert)
    return zahl === null || (Number.isFinite(zahl) && zahl >= 0) || t('ShopView.channelConfig.freeShippingFromInvalid')
}

/** Ein Abschlag von 100 % oder mehr ergäbe keinen Preis */
function wertPruefen(kanal) {
    return () => kanal.markup_type !== 'percent' || Number(kanal.markup_value) > -100
        || t('ShopView.channelConfig.invalidPercent')
}

// ── Laden und Speichern ──

let bereit = false
const timer = {}
const zuletzt = {}

function alsKanal(zeile) {
    return {
        channel_id: Number(zeile.channel_id),
        type: String(zeile.type),
        active: WAHR.includes(zeile.active),
        website_id: Number(zeile.website_id) || 0,
        markup_type: zeile.markup_type || 'none',
        markup_value: Number(zeile.markup_value) || 0,
        round_99: WAHR.includes(zeile.round_99),
        free_shipping_from: zeile.free_shipping_from === null || zeile.free_shipping_from === undefined
            ? '' : String(Number(zeile.free_shipping_from)),
        countries: alsListe(zeile.countries).map(String),
        excluded_delivery_terms: alsListe(alsObjekt(zeile.settings).excluded_delivery_terms).map(Number),
        delivery_term_stock_id: Number(alsObjekt(zeile.settings).delivery_term_stock_id) || null,
        delivery_term_dropshipping_id: Number(alsObjekt(zeile.settings).delivery_term_dropshipping_id) || null,
        parts: Number(zeile.parts) || 0,
        name: String(zeile.name || ''),
        auto_add_parts: WAHR.includes(zeile.auto_add_parts),
        // Für den Einstellungsbereich; ändert sich hier nicht mit
        settings: alsObjekt(zeile.settings),
        secrets_set: alsObjekt(zeile.secrets_set),
        deletable: WAHR.includes(zeile.deletable),
        // Gezählt, was das Löschen verhindert (getShopChannels)
        delete_blockers: {
            open_jobs: Number(alsObjekt(zeile.delete_blockers).open_jobs) || 0,
            invoices: Number(alsObjekt(zeile.delete_blockers).invoices) || 0,
            withdrawals: Number(alsObjekt(zeile.delete_blockers).withdrawals) || 0,
            ebay_orders: Number(alsObjekt(zeile.delete_blockers).ebay_orders) || 0,
        },
    }
}

/**
 * Was das Löschen eines abgeschalteten Kanals verhindert, als Liste lesbarer
 * Teile — etwa „3 offene Aufträge, 12 Rechnungen“. Belege bleiben für immer,
 * offene Aufträge erledigt der nächste Lauf.
 */
function loeschHindernisse(kanal) {
    const zahlen = kanal.delete_blockers || {}
    return [
        ['open_jobs', 'notDeletableOpenJobs'],
        ['invoices', 'notDeletableInvoices'],
        ['withdrawals', 'notDeletableWithdrawals'],
        ['ebay_orders', 'notDeletableEbayOrders'],
    ]
        .filter(([feld]) => zahlen[feld] > 0)
        .map(([feld, text]) => t(`ShopView.channelConfig.${text}`, { anzahl: zahlen[feld] }, zahlen[feld]))
}

/** Was gespeichert wird — zum Vergleich, damit Gleiches nicht erneut geht */
function nutzdaten(kanal) {
    return {
        channel_id: kanal.channel_id,
        active: kanal.active,
        markup_type: kanal.markup_type,
        markup_value: kanal.markup_type === 'none' ? 0 : Number(kanal.markup_value) || 0,
        round_99: kanal.round_99,
        free_shipping_from: freigrenzeWert(kanal.free_shipping_from),
        countries: [...kanal.countries].sort(),
        name: kanal.name.trim(),
        auto_add_parts: kanal.auto_add_parts,
        // nur der HugoShop läuft auf einer Webseite des Kundenportals
        ...(kanal.type === 'hugoshop' ? { website_id: Number(kanal.website_id) || 0 } : {}),
        // nur eBay kennt den Ausschluss; andere Kanäle lassen ihn unberührt
        ...(kanal.type === 'ebay' ? { excluded_delivery_terms: [...kanal.excluded_delivery_terms].sort((a, b) => a - b) } : {}),
        // Vorgaben für die Lieferzeit; 0 = keine
        ...(kanal.type !== 'kleinanzeigen' ? {
            delivery_term_stock_id: Number(kanal.delivery_term_stock_id) || 0,
            delivery_term_dropshipping_id: Number(kanal.delivery_term_dropshipping_id) || 0,
        } : {}),
    }
}

/** JSON-Spalten kommen je nach Treiber als Text oder schon gelesen */
function alsObjekt(wert) {
    if (wert && typeof wert === 'object') return wert
    try { return JSON.parse(wert || '{}') || {} } catch { return {} }
}
function alsListe(wert) {
    if (Array.isArray(wert)) return wert
    try { const liste = JSON.parse(wert || '[]'); return Array.isArray(liste) ? liste : [] } catch { return [] }
}

/**
 * Geheimnisse aller Kanäle — eigener Aufruf, getShopChannels liefert nur, ob
 * sie hinterlegt sind. Nur Systemadministratoren; ein Fehler blockiert die
 * Ansicht nicht, die Felder bleiben dann leer wie für alle anderen.
 */
async function geheimnisseLaden() {
    try {
        const antwort = await axios.post('/api/shop/', { action: 'getShopChannelSecrets', channel_id: 0 })
        if (!antwort.data?.success) {
            toasts.warning(shopFehler(antwort.data, i18n, 'ShopView.channelConfig.secretsLoadError').text)
            return
        }
        const geladen = alsObjekt(antwort.data.payload?.secrets)
        const naechste = {}
        Object.keys(geladen).forEach(id => { naechste[Number(id)] = alsObjekt(geladen[id]) })
        secrets.value = naechste
    } catch (e) {
        toasts.warning(shopFehler(e?.response?.data, i18n, 'ShopView.channelConfig.secretsLoadError').text)
    }
}

async function laden() {
    bereit = false
    laedt.value = true
    fehler.value = ''
    try {
        const antwort = await axios.post('/api/shop/', { action: 'getShopChannels' })
        if (!antwort.data?.success) {
            fehler.value = shopFehler(antwort.data, i18n, 'ShopView.channelConfig.loadError').text
            return
        }
        alleLaender.value = antwort.data.payload?.all_countries || []
        backendUrlVorschlag.value = antwort.data.payload?.backend_url_suggestion || ''
        ebayAcceptUrl.value = antwort.data.payload?.ebay_accept_url || ''
        versandarten.value = antwort.data.payload?.shipping_methods || []
        webseiten.value = antwort.data.payload?.websites || []
        arten.value = antwort.data.payload?.types || []
        artVorwaehlen()
        lieferbedingungen.value = antwort.data.payload?.delivery_terms || []
        kanaele.value = (antwort.data.payload?.channels || []).map(alsKanal)
        ausBackend.value = WAHR.includes(antwort.data.payload?.tax_included)
        kanaele.value.forEach(k => { zuletzt[k.channel_id] = JSON.stringify(nutzdaten(k)) })
        if (istAdmin.value) await geheimnisseLaden()
    } catch (e) {
        fehler.value = shopFehler(e?.response?.data, i18n, 'ShopView.channelConfig.loadError').text
    } finally {
        laedt.value = false
    }
    // Der Watcher läuft erst vor dem nächsten Rendern — sonst hielte er das
    // Laden für eine Eingabe
    await nextTick()
    bereit = true
    kanalOeffnen(props.fokus)
}

/**
 * Gliederung für die Seitennavigation der Ansicht „Verkaufskanäle“: jeder
 * Kanal in der gezeigten Reihenfolge mit der id seiner Karte
 */
const gliederung = computed(() => kanaele.value.map(k => ({
    id: `kanal-${k.channel_id}`,
    title: k.name || artName(k.type),
    icon: kanalIcon(k.type),
    active: !!k.active,
})))
defineExpose({ gliederung })

/**
 * Öffnet die Einstellungen eines Kanals und springt zu seiner Karte
 *
 * Gesprungen wird erst, wenn das Aufklappen fertig ist: vorher ist die Seite
 * unter dem letzten Kanal zu kurz, der Browser hält dann zu früh an, und die
 * Karte bleibt unten stehen. Den Abstand zur festen Kopfleiste hält
 * scroll-margin-top (.kanal-karte).
 */
async function kanalOeffnen(id) {
    if (!id || !kanaele.value.some(k => k.channel_id === id)) return
    einstellungenOffen.value = { ...einstellungenOffen.value, [id]: 0 }
    await nextTick()
    setTimeout(() => {
        document.getElementById(`kanal-${id}`)?.scrollIntoView({ behavior: 'smooth', block: 'start' })
    }, AUFKLAPPEN_MS)
}

/** Dauer des Aufklappens bei Vuetify-Panels (Übergang 0,3 s) und etwas Luft */
const AUFKLAPPEN_MS = 350

async function speichern(kanal) {
    const daten = nutzdaten(kanal)
    const stand = JSON.stringify(daten)
    if (stand === zuletzt[kanal.channel_id]) return
    if (daten.markup_type === 'percent' && daten.markup_value <= -100) return
    if (freigrenzePruefen(kanal.free_shipping_from) !== true) return
    if (!daten.name) return
    const geschaltet = JSON.parse(zuletzt[kanal.channel_id] || '{}').active !== daten.active

    speichert.value = { ...speichert.value, [kanal.channel_id]: true }
    try {
        const antwort = await axios.post('/api/shop/', { action: 'saveShopChannel', ...daten })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.channelConfig.saveError').text)
            return
        }
        // Das Backend lässt den letzten eingeschalteten Kanal eingeschaltet —
        // gilt dann dessen Stand
        const aktiv = antwort.data.payload?.active
        if (typeof aktiv === 'boolean' && aktiv !== kanal.active) {
            kanal.active = aktiv
        }
        zuletzt[kanal.channel_id] = JSON.stringify(nutzdaten(kanal))
        toasts.success(antwort.data.payload?.republish
            ? t('ShopView.channelConfig.republishQueued')
            : t('ShopView.channelConfig.saved'))
        // Ob sich der Kanal löschen lässt, hängt am Schalter und an den
        // Aufträgen, die das Abschalten anlegt — dafür neu laden
        if (geschaltet) {
            await laden()
        }
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.channelConfig.saveError').text)
    } finally {
        speichert.value = { ...speichert.value, [kanal.channel_id]: false }
    }
}

watch(kanaele, liste => {
    if (!bereit) return
    liste.forEach(kanal => {
        if (JSON.stringify(nutzdaten(kanal)) === zuletzt[kanal.channel_id]) return
        clearTimeout(timer[kanal.channel_id])
        timer[kanal.channel_id] = setTimeout(() => {
            delete timer[kanal.channel_id]
            speichern(kanal)
        }, 800)
    })
}, { deep: true })

// ── Anlegen und Löschen ──

const neu = reactive({ type: 'hugoshop', name: '' })
const legtAn = ref(false)

/** Die Vorwahl gilt nur beim ersten Laden — danach zählt, was der Benutzer gewählt hat */
let artVorgewaehlt = false
function artVorwaehlen() {
    if (artVorgewaehlt) return
    artVorgewaehlt = true
    if (arten.value.includes(props.neueArt)) neu.type = props.neueArt
}

async function anlegen() {
    if (!neu.type || !neu.name.trim()) return
    legtAn.value = true
    try {
        const antwort = await axios.post('/api/shop/', { action: 'createShopChannel', type: neu.type, name: neu.name.trim() })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.channelConfig.createError').text)
            return
        }
        toasts.success(t('ShopView.channelConfig.created'))
        neu.name = ''
        await laden()
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.channelConfig.createError').text)
    } finally {
        legtAn.value = false
    }
}

const loeschDialog = ref(false)
const zuLoeschen = ref(null)
const loescht = ref(false)

function loeschenFragen(kanal) {
    zuLoeschen.value = kanal
    loeschDialog.value = true
}

async function loeschen() {
    if (!zuLoeschen.value) return
    loescht.value = true
    try {
        const antwort = await axios.post('/api/shop/', { action: 'deleteShopChannel', channel_id: zuLoeschen.value.channel_id })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.channelConfig.deleteError').text)
            return
        }
        toasts.success(t('ShopView.channelConfig.deleted'))
        loeschDialog.value = false
        await laden()
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.channelConfig.deleteError').text)
    } finally {
        loescht.value = false
    }
}

async function ladeVorlagensaetze() {
    try {
        const antwort = await axios.post('/api/shop/', { action: 'getShopTemplateSets' })
        if (antwort.data?.success) {
            quellen.value = { ...quellen.value, shopTemplateSets: antwort.data.payload?.sets || [] }
        }
    } catch {
        // Ohne Liste bleibt die Auswahl leer — der gespeicherte Satz gilt weiter
    }
}

/**
 * Bildformate für das Feld „Bildformat“ der Marktplatz-Kanäle: „Beibehalten“
 * und je Kanalart, was der Marktplatz annimmt (channels.<art>.accepted vom
 * Server); was der Server nicht schreiben kann, steht ausgegraut mit Grund da.
 */
async function ladeBildformate() {
    try {
        const { formats = [], channels = {} } = await shopMediaApi.formats()
        const auswahl = art => [
            { value: '', title: t('crm_fields.shopImageFormatOriginal') },
            ...formats
                .filter(f => (channels[art]?.accepted || []).includes(f.value))
                .map(f => ({
                    value: f.value,
                    title: f.title,
                    props: f.available ? {} : { disabled: true, subtitle: t('crm_fields.shopImageFormatUnavailable') },
                })),
        ]
        quellen.value = { ...quellen.value, ebayImageFormats: auswahl('ebay'), kleinanzeigenImageFormats: auswahl('kleinanzeigen') }
    } catch {
        // Ohne Liste bleibt die Auswahl leer — das gespeicherte Format gilt weiter
    }
}

/** Kategoriebaum von Kleinanzeigen (Blätter) für die Kanalvorgabe; die Kanalkarte ruft es nach dem Laden erneut */
async function ladeKleinanzeigenKategorien() {
    try {
        const antwort = await axios.post('/api/shop/', { action: 'getKleinanzeigenCategories' })
        if (antwort.data?.success) {
            quellen.value = { ...quellen.value, kleinanzeigenCategories: (antwort.data.payload?.categories || []).filter(k => k.is_leaf) }
        }
    } catch {
        // Ohne Baum bleibt die Auswahl leer — der gespeicherte Pfad gilt weiter
    }
}

onMounted(() => {
    laden()
    ladeVorlagensaetze()
    ladeKleinanzeigenKategorien()
    ladeBildformate()
})

// Ausstehende Änderungen nicht verlieren, wenn der Reiter gewechselt wird
onBeforeUnmount(() => {
    Object.keys(timer).forEach(id => {
        clearTimeout(timer[id])
        const kanal = kanaele.value.find(k => k.channel_id === Number(id))
        if (kanal) speichern(kanal)
    })
})
</script>

<style scoped>
/* Abstand zur festen Kopfleiste beim Anspringen eines Kanals (kanalOeffnen) */
.kanal-karte {
    scroll-margin-top: 72px;
}
/* Ab mittlerer Breite blättert der Inhalt in einer eigenen Spalte unter der
   Kopfleiste (shop-nav-layout.vue): dort genügt ein kleiner Abstand */
@media (min-width: 960px) {
    .kanal-karte {
        scroll-margin-top: var(--oserp-gap-sm);
    }
}
</style>
