<!-- src/features/shop/components/shop-channel-settings.vue -->
<!--
    Einstellungen einer Instanz in der Kanalkarte (dev/shop-mehrere-kanaele.md,
    Schritt 5): Adressen, Shop-Schlüssel, HugoCMS (samt seiner Freigaben, nur
    lesend), PayPal und Mails eines HugoShops; Zugang, Richtlinien und
    Bestellabruf eines eBay-Kanals. Die Felder stehen in
    shopChannelSettingsConfig.js und werden wie im Reiter „Shop" über
    shop-config-field dargestellt.

    Gespeichert wird verzögert nach jeder Änderung (saveShopChannelSettings).
    Geheimnisse: Systemadministratoren bekommen sie über getShopChannelSecrets
    verdeckt in die Felder (Auge-Symbol zum Anzeigen). Für alle anderen bleibt
    das Feld leer, der Platzhalter sagt, ob etwas hinterlegt ist, und nur ein
    neu eingegebener Wert geht hinaus. Ein geleertes Feld behält den
    gespeicherten Wert.
-->
<template>
    <div>
        <v-alert type="info" variant="tonal" density="compact" class="mb-2">
            <v-icon start size="small">mdi-shield-key-outline</v-icon>
            {{ t(secretsVisible ? 'crm_fields.shopSecretsNoticeAdmin' : 'crm_fields.shopSecretsNotice') }}
        </v-alert>

        <template v-for="(feld, index) in felder" :key="feld.name + '-' + index">
            <div v-if="feld.type === 'headline'" class="text-subtitle-2 text-primary mt-4 pt-4">
                {{ t(feld.label) }}
                <v-divider class="mt-1" />
            </div>

            <!-- Normale Hintergrundfarbe mit Rahmen; ob eine Gruppe gerade gilt,
                 zeigt das Chip im Titel (activeWhen) -->
            <v-card
                v-else-if="feld.type === 'group'"
                variant="outlined"
                class="my-3"
            >
                <v-card-item>
                    <template #prepend>
                        <v-icon :icon="feld.icon || 'mdi-folder-outline'" />
                    </template>
                    <v-card-title class="text-subtitle-1">
                        {{ t(feld.label) }}
                        <v-chip
                            v-if="feld.activeWhen"
                            size="x-small"
                            :color="istAktiv(feld) ? 'success' : 'grey'"
                            variant="flat"
                            class="ml-2"
                        >
                            {{ istAktiv(feld) ? t('crm_fields.shopGroupActive') : t('crm_fields.shopGroupInactive') }}
                        </v-chip>
                    </v-card-title>
                    <v-card-subtitle v-if="feld.tooltip">{{ t(feld.tooltip) }}</v-card-subtitle>
                </v-card-item>

                <v-card-text class="pt-0">
                    <template v-for="unterfeld in feld.fields" :key="unterfeld.name">
                        <!-- eBay: Rücksprungadresse, die beim RuName einzutragen ist -->
                        <div v-if="unterfeld.before === 'ebayAcceptUrl'" class="text-body-2 mt-2 mb-3 d-flex align-center flex-wrap ga-2">
                            <template v-if="ebayAcceptUrl">
                                {{ t('ShopView.ebay.setup.acceptUrl') }}
                                <code class="adresse">{{ ebayAcceptUrl }}</code>
                                <v-btn size="x-small" variant="tonal" prepend-icon="mdi-content-copy" @click="adresseKopieren(ebayAcceptUrl)">{{ t('ShopView.ebay.setup.copy') }}</v-btn>
                            </template>
                            <template v-else>
                                <span class="text-warning">{{ t('ShopView.ebay.setup.publicHostMissing') }}</span>
                                <v-btn size="x-small" variant="tonal" prepend-icon="mdi-cog-outline" :to="{ name: 'client-defaults', query: { tab: 'shop', focus: 'ebay_public_host' } }">{{ t('ShopView.ebay.setup.enterPublicHost') }}</v-btn>
                            </template>
                        </div>
                        <!-- eBay: Richtlinien und Lagerorte aus dem eBay-Konto laden -->
                        <div v-if="unterfeld.before === 'ebaySellerSetup'" class="text-body-2 mt-4 mb-3">
                            <div v-if="!gesetzt.refresh_token" class="text-medium-emphasis">{{ t('ShopView.ebay.setup.sellerHint') }}</div>
                            <template v-else>
                                <v-btn size="small" variant="tonal" prepend-icon="mdi-cloud-download-outline" :loading="verkaeuferLaedt" @click="verkaeuferLaden">{{ t('ShopView.ebay.setup.sellerLoad') }}</v-btn>
                                <v-btn v-if="kannRichtlinienAnlegen" size="small" variant="tonal" class="ml-2" prepend-icon="mdi-file-document-plus-outline" @click="richtlinienDialog = true">{{ t('ShopView.ebay.setup.standardPolicies.create') }}</v-btn>
                                <v-alert v-if="verkaeuferFehler" type="warning" variant="tonal" density="compact" class="mt-2">{{ verkaeuferFehler }}</v-alert>
                                <v-alert v-if="verkaeufer?.policies_off" type="info" variant="tonal" density="compact" class="mt-2">
                                    <template v-if="verkaeufer.policies_pending || freischaltungBeantragt">{{ t('ShopView.ebay.setup.policiesPending') }}</template>
                                    <template v-else>
                                        <div>{{ t('ShopView.ebay.setup.policiesOff') }}</div>
                                        <v-btn v-if="verkaeufer.can_opt_in" size="small" variant="tonal" class="mt-2" prepend-icon="mdi-lock-open-check-outline" :loading="schaltetFrei" @click="richtlinienFreischalten">{{ t('ShopView.ebay.setup.policiesOptIn') }}</v-btn>
                                    </template>
                                </v-alert>
                                <v-alert v-if="rechtFehlt" type="warning" variant="tonal" density="compact" class="mt-2">
                                    {{ t('ShopView.ebay.setup.sellerReconnect') }}
                                    <v-btn size="small" variant="tonal" prepend-icon="mdi-login" :loading="verbindet" :disabled="Boolean(zumVerbindenFehlt.length)" @click="mitEbayVerbinden">{{ t('ShopView.ebay.setup.reconnect') }}</v-btn>
                                </v-alert>
                                <v-alert v-else-if="!verkaeufer?.policies_off && fehlendeRichtlinien.length" type="info" variant="tonal" density="compact" class="mt-2">
                                    {{ t('ShopView.ebay.setup.sellerEmpty', { fields: fehlendeRichtlinien.map(feld => t(feld.label)).join(', ') }) }}
                                </v-alert>
                                <EbayPoliciesDialog
                                    v-model="richtlinienDialog"
                                    :channel-id="channelId"
                                    :missing="fehlendeRichtlinien.map(feld => feld.ebayList)"
                                    :rows="versandOhneRichtlinie"
                                    @created="richtlinienAngelegt"
                                />
                            </template>
                        </div>
                        <!-- eBay: noch kein Lagerort — mit der Firmenadresse anlegen -->
                        <v-alert v-if="unterfeld.before === 'ebayLocation' && lagerortFehlt" type="info" variant="tonal" density="compact" class="mt-2 mb-3">
                            <template v-if="verkaeufer.address?.complete">
                                <div>{{ t('ShopView.ebay.setup.locationMissing') }}</div>
                                <div class="font-weight-medium">{{ firmenadresse }}</div>
                                <v-btn size="small" variant="tonal" class="mt-2" prepend-icon="mdi-map-marker-plus-outline" :loading="lagerortEntsteht" @click="lagerortAnlegen">{{ t('ShopView.ebay.setup.locationCreate') }}</v-btn>
                            </template>
                            <template v-else>
                                {{ t('ShopView.ebay.setup.locationNoAddress') }}
                                <v-btn size="small" variant="tonal" prepend-icon="mdi-cog-outline" :to="{ name: 'client-defaults', query: { tab: 'company', focus: 'address_country' } }">{{ t('ShopView.ebay.setup.enterPublicHost') }}</v-btn>
                            </template>
                        </v-alert>
                        <ShopConfigField
                            :field="feldMitAuswahl(unterfeld)"
                            :werte="werte"
                            :quellen="alleQuellen"
                            :gesetzt="gesetzt"
                        />
                        <!-- eBay: Anmeldung, die das Refresh-Token holt -->
                        <div v-if="unterfeld.after === 'ebayConnect'" class="text-body-2 mt-n2 mb-4 d-flex align-center flex-wrap ga-2">
                            <v-btn
                                size="small"
                                color="primary"
                                :variant="gesetzt.refresh_token ? 'tonal' : 'flat'"
                                prepend-icon="mdi-login"
                                :loading="verbindet"
                                :disabled="Boolean(zumVerbindenFehlt.length)"
                                @click="mitEbayVerbinden"
                            >
                                {{ t(gesetzt.refresh_token ? 'ShopView.ebay.setup.reconnect' : 'ShopView.ebay.setup.connect') }}
                            </v-btn>
                            <span v-if="zumVerbindenFehlt.length" class="text-medium-emphasis">{{ t('ShopView.ebay.setup.connectMissing', { fields: zumVerbindenFehlt.join(', ') }) }}</span>
                        </div>
                        <!-- eBay: abweichende Versandrichtlinie je Versandart -->
                        <EbayShippingPolicies
                            v-if="unterfeld.after === 'ebayShippingPolicies'"
                            :channel-id="channelId"
                            :methods="shippingMethods"
                            :policies="settings.fulfillment_policies || {}"
                            :options="verkaeufer?.fulfillment_policies || []"
                            :assign="methodenNeu"
                            @change="methodenRichtlinien = $event"
                        />
                    </template>

                    <!-- eBay: Verbindungstest, Bestellabruf, Stand dieses Kanals -->
                    <EbayStatusConfig v-if="feld.action === 'ebayPanel'" :channel-id="channelId" class="mt-2" />
                    <!-- Kleinanzeigen: Board, Anfragen holen, Feed-Adressen -->
                    <KleinanzeigenStatusConfig v-if="feld.action === 'kleinanzeigenPanel'" :channel-id="channelId" class="mt-2" @categories="$emit('kleinanzeigen-categories')" />

                    <!-- Verbindung zu HugoCMS prüfen: Adresse und Schlüssel stehen bei
                         der Webseite des Kanals (Firmenkonfiguration → Kundenportal); hier geht es um
                         die Freigaben, an denen sich die Adressmuster ausrichten -->
                    <template v-if="feld.action === 'hugocmsTest'">
                        <v-btn
                            variant="tonal"
                            size="small"
                            prepend-icon="mdi-lan-connect"
                            :loading="hugocmsPrueft"
                            @click="hugocmsPruefen"
                        >
                            {{ t('crm_fields.shopHugoCmsTest') }}
                        </v-btn>
                        <v-alert
                            v-if="hugocmsErgebnis"
                            :type="hugocmsErgebnis.art"
                            variant="tonal"
                            density="compact"
                            class="mt-3"
                        >
                            <div v-for="(zeile, nr) in hugocmsErgebnis.zeilen" :key="nr">{{ zeile }}</div>
                        </v-alert>

                        <!-- Konfigurationsprüfung der Webseite (site_checks): passt die
                             Hugo-Konfiguration zu Paket und Einstellungen? Befunde mit dem
                             Eintrag für die config.json; geschrieben wird dort nichts -->
                        <div v-if="siteBefunde || siteFehler" class="mt-4" style="max-width: 90ch">
                            <div class="text-subtitle-2">{{ t('crm_fields.shopSiteCheck') }}</div>
                            <v-alert v-if="siteFehler" type="info" variant="tonal" density="compact" class="mt-2">
                                {{ t('crm_fields.shopSiteCheck_UNAVAILABLE', { error: siteFehler }) }}
                            </v-alert>
                            <v-alert v-else-if="!siteBefunde.length" type="success" variant="tonal" density="compact" class="mt-2">
                                {{ t('crm_fields.shopSiteCheckOk') }}
                            </v-alert>
                            <v-alert
                                v-for="(befund, nr) in siteBefunde"
                                :key="nr"
                                :type="befund.art"
                                variant="tonal"
                                density="compact"
                                class="mt-2"
                            >
                                <div>{{ t(`crm_fields.shopSiteCheck_${befund.code}`, befund.params || {}) }}</div>
                                <template v-if="befund.fix">
                                    <div class="text-caption mt-2">{{ t(befund.params?.file ? 'crm_fields.shopSiteCheckFixFile' : 'crm_fields.shopSiteCheckFix') }}</div>
                                    <pre class="text-body-2 mt-1" style="white-space: pre-wrap">{{ befund.fix }}</pre>
                                </template>
                            </v-alert>
                            <!-- Behebbare Befunde von HugoCMS in die Konfiguration schreiben lassen -->
                            <SiteConfigApply
                                :befunde="siteBefunde"
                                :stand="siteApply"
                                api="/api/shop/"
                                action="applyShopSiteConfig"
                                :payload="{ channel_id: channelId, url: werte.hugocms_url || '', key: werte.hugocms_key || '' }"
                                :disabled="hugocmsPrueft"
                                @applied="hugocmsPruefen"
                            />
                        </div>

                        <!-- Freigaben: legt HugoCMS fest (Projekteinstellungen →
                             Shop-Erweiterung), hier nur lesend; der Lauf holt sie
                             bei jeder Übertragung selbst -->
                        <div v-if="freigaben" class="pt-1 mt-4" style="max-width: 70ch">
                            <div class="text-subtitle-2">{{ t('crm_fields.shopHugoCmsGrants') }}</div>
                            <div class="text-caption text-medium-emphasis mb-2">{{ t('crm_fields.shopHugoCmsGrants_help') }}</div>
                            <v-text-field
                                v-for="freigabe in FREIGABEN.filter(f => !f.optional || typeof freigaben[f.feld] === 'string')"
                                :key="freigabe.feld"
                                :model-value="freigabe.datei ? freigaben[freigabe.feld] : freigaben[freigabe.feld] + '/'"
                                :label="t(freigabe.label)"
                                :prepend-inner-icon="freigabe.icon"
                                readonly
                                variant="outlined"
                                density="compact"
                                hide-details
                                class="pt-2 mb-2"
                            />
                            <!-- Medienfreigabe neben static/: Hugo liefert die Dateien
                                 nicht aus, die Seiten zeigten kein Bild -->
                            <v-alert
                                v-if="freigabenAusserhalb.length"
                                type="warning"
                                variant="tonal"
                                density="compact"
                                class="mt-2"
                            >
                                <div>{{ t('crm_fields.shopHugoCmsGrantOutsideStatic') }}</div>
                                <div v-for="freigabe in freigabenAusserhalb" :key="freigabe.feld">
                                    {{ t(freigabe.label) }}: {{ freigaben[freigabe.feld] }}/
                                </div>
                            </v-alert>
                            <!-- Adressmuster passend zu den Freigaben (E5): nur ein
                                 Vorschlag, die Felder bleiben einstellbar -->
                            <v-alert
                                v-if="musterAbweichungen.length"
                                type="warning"
                                variant="tonal"
                                density="compact"
                                class="mt-2"
                            >
                                <div>{{ t('crm_fields.shopLinkSuggestion') }}</div>
                                <div v-for="abweichung in musterAbweichungen" :key="abweichung.feld">
                                    {{ t(abweichung.label) }}: {{ abweichung.ist || '—' }} → {{ abweichung.vorschlag }}
                                </div>
                                <v-btn size="small" variant="tonal" class="mt-2" @click="musterUebernehmen">
                                    {{ t('crm_fields.shopLinkSuggestionApply') }}
                                </v-btn>
                            </v-alert>
                        </div>

                        <v-divider class="mt-4" />
                        <!-- Signaturschlüssel dieser Installation: in HugoCMS eintragen,
                             dann überträgt der Lauf Weiterleiter und 404-Seite selbst
                             (dev/shop-php-signatur.md) -->
                        <v-text-field
                            v-if="signaturSchluessel"
                            :model-value="signaturSchluessel"
                            :label="t('crm_fields.shopSigningKey')"
                            :hint="t('crm_fields.shopSigningKey_help')"
                            persistent-hint
                            readonly
                            variant="outlined"
                            density="compact"
                            prepend-inner-icon="mdi-shield-key-outline"
                            class="mt-4"
                            style="max-width: 70ch"
                            @focus="$event.target.select()"
                        >
                            <template #append-inner>
                                <v-btn
                                    :icon="signaturKopiert ? 'mdi-check' : 'mdi-content-copy'"
                                    variant="text"
                                    size="small"
                                    :title="t('crm_fields.shopSigningKeyCopy')"
                                    @click="signaturKopieren"
                                />
                            </template>
                        </v-text-field>
                        <div v-else-if="signaturGeladen" class="text-caption text-medium-emphasis mt-4">
                            {{ t('crm_fields.shopSigningKeyMissing') }}
                            <router-link v-if="oserp.session.is_admin" :to="{ name: 'system-settings', hash: '#shop-signing' }" class="ms-1 text-primary">{{ t('crm_fields.shopSigningKeyOpen') }}</router-link>
                        </div>
                    </template>
                </v-card-text>
            </v-card>

            <template v-else>
                <ShopConfigField
                    :field="feld"
                    :werte="werte"
                    :quellen="alleQuellen"
                    :gesetzt="gesetzt"
                />

                <!-- Adresse des Shop-Zugangs von OpensourceERP prüfen: plausibel,
                     direkt von hier, über die Webseite (testShopBackendUrl) -->
                <div v-if="feld.action === 'backendTest'" class="mb-4">
                    <v-btn
                        variant="tonal"
                        size="small"
                        prepend-icon="mdi-lan-connect"
                        :loading="backendPrueft"
                        @click="backendPruefen"
                    >
                        {{ t('crm_fields.shopBackendTest') }}
                    </v-btn>
                    <v-alert
                        v-for="(schritt, nr) in backendErgebnis"
                        :key="nr"
                        :type="schritt.art"
                        variant="tonal"
                        density="compact"
                        class="mt-2"
                        style="max-width: 90ch; white-space: pre-line"
                    >
                        <strong>{{ t(`crm_fields.shopBackendTestStep_${schritt.schritt}`) }}:</strong>
                        {{ t(`crm_fields.shopBackendTest_${schritt.code}`, schritt.params || {}) }}
                    </v-alert>
                </div>
            </template>
        </template>
    </div>
</template>

<script setup>
import { reactive, ref, computed, watch, onBeforeUnmount, defineAsyncComponent } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import SiteConfigApply from '@/core/views/config/tabs/portal/site-config-apply.vue'
import ShopConfigField from '@/core/views/config/tabs/shop-config-field.component.vue'
import shopChannelSettingsConfig, { channelSettingFields } from './shopChannelSettingsConfig.js'
import { shopFehler } from '../composables/useShop.js'
import { useEbayConnect } from '../composables/useEbayConnect.js'
import EbayCategoryField from './ebay-category.field.vue'
import * as toasts from '@/core/utils/toasts.js'
import { oserpStore } from '@/core/stores/oserp.store.js'

const EbayStatusConfig = defineAsyncComponent(() => import('./shop-ebay-status.vue'))
const EbayPoliciesDialog = defineAsyncComponent(() => import('./shop-ebay-policies.dialog.vue'))
const EbayShippingPolicies = defineAsyncComponent(() => import('./shop-ebay-shipping-policies.vue'))
const KleinanzeigenStatusConfig = defineAsyncComponent(() => import('./shop-kleinanzeigen-status.vue'))

/** Kategoriebaum von Kleinanzeigen neu geladen — die Kanalkarte holt die Auswahlliste nach */
defineEmits(['kleinanzeigen-categories'])

const props = defineProps({
    channelId: { type: Number, required: true },
    /** Art: hugoshop, ebay oder kleinanzeigen */
    type: { type: String, required: true },
    /** settings des Kanals, wie getShopChannels sie liefert */
    settings: { type: Object, default: () => ({}) },
    /** Geheimnisse: Schlüssel -> hinterlegt */
    secretsSet: { type: Object, default: () => ({}) },
    /** Geheimnisse: Schlüssel -> Wert (getShopChannelSecrets), nur für Systemadministratoren gefüllt */
    secrets: { type: Object, default: () => ({}) },
    /** Systemadministrator: Geheimnisse stehen in den Feldern und bleiben nach dem Speichern stehen */
    secretsVisible: { type: Boolean, default: false },
    /** Auswahllisten (Vorlagensätze) */
    quellen: { type: Object, default: () => ({}) },
    /** Adresse, unter der OpensourceERP gerade läuft, mit Shop-Zugang — für ein leeres backend_url */
    backendUrlVorschlag: { type: String, default: '' },
    /** Rücksprungadresse für eBay (getShopChannels); leer, solange die öffentliche Adresse fehlt */
    ebayAcceptUrl: { type: String, default: '' },
    /** Versandarten (getShopChannels) — für ihre Versandrichtlinie bei eBay */
    shippingMethods: { type: Array, default: () => [] },
})

const i18n = useI18n()
const { t } = i18n
const oserp = oserpStore()

const felder = computed(() => shopChannelSettingsConfig[props.type] || [])
const alleFelder = computed(() => channelSettingFields(props.type))

const WAHR = [true, 't', 'true', '1', 1, 'y', 'yes']

/** Werte für die Felder: Wahrheitswerte als boolean, Geheimnisse aus secrets (sonst leer) */
const werte = reactive({})
/** Gespeicherte Umgebung, Marktplatz und Sprache — danach sucht das Backend eBay-Kategorien */
const ebayMarkt = ref('')
const ebayMarktMerken = () => { ebayMarkt.value = [werte.environment, werte.marketplace_id, werte.content_language].join('|') }
const gesetzt = ref({ ...props.secretsSet })

function uebernehmen() {
    alleFelder.value.forEach(feld => {
        const wert = props.settings?.[feld.name]
        if (feld.type === 'checkbox') {
            werte[feld.name] = WAHR.includes(wert)
        } else if (feld.type === 'password') {
            werte[feld.name] = props.secretsVisible ? String(props.secrets?.[feld.name] ?? '') : ''
        } else {
            werte[feld.name] = wert === null || wert === undefined ? '' : String(wert)
        }
    })
}
uebernehmen()

/**
 * Gilt diese Gruppe gerade? (PayPal: das Paar, das der Schalter wählt)
 */
function istAktiv(gruppe) {
    if (!gruppe.activeWhen) return true
    return Boolean(werte[gruppe.activeWhen.field]) === Boolean(gruppe.activeWhen.value)
}

// ── Speichern ──

/** Was gespeichert würde: Einstellungen und neu eingegebene Geheimnisse */
function nutzdaten() {
    const settings = {}
    const secrets = {}
    alleFelder.value.forEach(feld => {
        const wert = werte[feld.name]
        if (feld.type === 'password') {
            if (String(wert || '').trim() !== '') secrets[feld.name] = String(wert)
        } else if (feld.type === 'checkbox') {
            settings[feld.name] = wert ? '1' : '0'
        } else {
            settings[feld.name] = wert === null || wert === undefined ? '' : String(wert)
        }
    })
    return { settings, secrets }
}

let zuletzt = JSON.stringify(nutzdaten())
ebayMarktMerken()
let timer = null
const speichert = ref(false)

// Leere Adresse des Shop-Zugangs: mit der Adresse vorbelegen, unter der
// OpensourceERP gerade aufgerufen wird. Nach „zuletzt“, damit die Vorbelegung
// als Änderung zählt und gespeichert wird — sonst stünde sie nur im Formular.
if ('hugoshop' === props.type && props.backendUrlVorschlag && '' === String(werte.backend_url || '').trim()) {
    werte.backend_url = props.backendUrlVorschlag
}

async function speichern() {
    const daten = nutzdaten()
    const stand = JSON.stringify(daten)
    if (stand === zuletzt) return

    speichert.value = true
    try {
        const antwort = await axios.post('/api/shop/', {
            action: 'saveShopChannelSettings',
            channel_id: props.channelId,
            ...daten,
        })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.channelConfig.settingsSaveError').text)
            return
        }
        gesetzt.value = { ...(antwort.data.payload?.secrets_set || {}) }
        // Ohne Administratorrechte verschwinden gespeicherte Geheimnisse aus dem
        // Feld — der Platzhalter sagt danach „hinterlegt"; Administratoren
        // sehen sie weiter
        if (!props.secretsVisible) {
            alleFelder.value.filter(feld => feld.type === 'password').forEach(feld => { werte[feld.name] = '' })
        }
        zuletzt = JSON.stringify(nutzdaten())
        ebayMarktMerken()
        // Felder, die das Backend nicht kennt (shop_channel_setting_keys), sind
        // nicht gespeichert — meist fehlt das Upstall. Beschriftung statt Schlüssel.
        const abgelehnt = antwort.data.payload?.rejected_keys || []
        if (abgelehnt.length) {
            const namen = abgelehnt.map(schluessel => {
                const feld = alleFelder.value.find(f => f.name === schluessel)
                return feld ? t(feld.label) : schluessel
            })
            toasts.warning(t('ShopView.channelConfig.settingsRejected', { fields: namen.join(', ') }), { timer: 15000 })
        } else {
            toasts.success(t('ShopView.channelConfig.settingsSaved'))
        }
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.channelConfig.settingsSaveError').text)
    } finally {
        speichert.value = false
    }
}

watch(werte, () => {
    if (JSON.stringify(nutzdaten()) === zuletzt) return
    clearTimeout(timer)
    timer = setTimeout(() => {
        timer = null
        speichern()
    }, 800)
}, { deep: true })

// Ausstehende Änderungen nicht verlieren, wenn die Karte zugeklappt wird
onBeforeUnmount(() => {
    if (timer) {
        clearTimeout(timer)
        speichern()
    }
})

// ── Adresse des Shop-Zugangs von OpensourceERP ──

const backendPrueft = ref(false)
/** Liste der Schritte aus testShopBackendUrl, oder eine einzelne Fehlermeldung */
const backendErgebnis = ref([])

/**
 * Prüft die Adresse — mit den Werten im Formular, auch wenn sie noch nicht
 * gespeichert sind; leere Felder heißen: der gespeicherte Wert gilt
 */
async function backendPruefen() {
    backendPrueft.value = true
    backendErgebnis.value = []
    try {
        const antwort = await axios.post('/api/shop/', {
            action: 'testShopBackendUrl',
            channel_id: props.channelId,
            backend_url: werte.backend_url || '',
            base_url: werte.base_url || '',
            hugocms_url: werte.hugocms_url || '',
            key: werte.public_key || '',
        })
        backendErgebnis.value = antwort.data?.success
            ? (antwort.data.payload?.schritte || [])
            : [{ schritt: 'direkt', art: 'error', code: 'FAILED', params: { error: antwort.data?.debug || antwort.data?.text || '' } }]
    } catch (e) {
        backendErgebnis.value = [{ schritt: 'direkt', art: 'error', code: 'FAILED', params: { error: e?.message || '' } }]
    } finally {
        backendPrueft.value = false
    }
}

// ── HugoCMS ──

const hugocmsPrueft = ref(false)
const hugocmsErgebnis = ref(null)
/** Konfigurationsprüfung der Webseite (site_checks): Liste der Befunde, null = keine Prüfung */
const siteBefunde = ref(null)
/** Kann HugoCMS die behebbaren Befunde selbst schreiben? (site_apply der Prüfung) */
const siteApply = ref(null)
/** Grund, wenn HugoCMS die Konfiguration nicht liefert (altes HugoCMS, kein Hugo) */
const siteFehler = ref('')
/** Freigaben aus HugoCMS, nach „Verbindung prüfen"; null = (noch) keine */
const freigaben = ref(null)

/** Freigaben in der Reihenfolge der Projekteinstellungen von HugoCMS */
const FREIGABEN = [
    { feld: 'contentDir', label: 'crm_fields.shopHugoCmsGrantContentDir', icon: 'mdi-file-document-multiple-outline' },
    { feld: 'categoryGroups', label: 'crm_fields.shopHugoCmsGrantCategoryGroups', icon: 'mdi-file-tree-outline', datei: true },
    { feld: 'images', label: 'crm_fields.shopHugoCmsGrantImages', icon: 'mdi-image-multiple-outline' },
    { feld: 'thumbnails', label: 'crm_fields.shopHugoCmsGrantThumbnails', icon: 'mdi-image-size-select-small' },
    // Downloads kennt HugoCMS seit 2026-10-14; ein älteres meldet sie nicht
    { feld: 'downloads', label: 'crm_fields.shopHugoCmsGrantDownloads', icon: 'mdi-download-outline', optional: true },
    { feld: 'package', label: 'crm_fields.shopHugoCmsGrantPackage', icon: 'mdi-package-variant-closed' },
]

/**
 * Adresse der Produktseiten aus ihrem Verzeichnis: Hugo legt
 * content/<sprache>/<abschnitt>/x.md unter /<abschnitt>/x/ ab, wenn die
 * Sprache die Vorgabe ohne eigenes Unterverzeichnis ist. Andere Sprachen und
 * eigene Permalinks ergeben andere Adressen — deshalb nur ein Vorschlag.
 */
function seitenMuster(verzeichnis) {
    const teile = String(verzeichnis || '').split('/').filter(Boolean)
    if (teile[0] !== 'content' || teile.length < 2) return ''
    teile.shift()
    if (teile.length > 1 && /^[a-z]{2}(-[a-z]{2,4})?$/i.test(teile[0])) teile.shift()
    return '/' + teile.join('/') + '/%s/'
}

/** Adresse von Dateien unter static/: Hugo liefert sie unter / aus */
function statischesMuster(verzeichnis) {
    const teile = String(verzeichnis || '').split('/').filter(Boolean)
    if (teile[0] !== 'static' || teile.length < 2) return ''
    return '/' + teile.slice(1).join('/') + '/%s'
}

/** Medienfreigaben, die nicht unter static/ liegen — Hugo liefert sie nicht aus */
const freigabenAusserhalb = computed(() => {
    // Überträgt der HugoShop keine Medien, liefert sie der Webserver aus
    // eigenen Verzeichnissen aus — die Freigaben von HugoCMS zählen dann nicht
    if (!freigaben.value || !werte.media_transfer) return []
    return FREIGABEN
        .filter(f => ['images', 'thumbnails', 'downloads'].includes(f.feld))
        .filter(f => {
            const wert = String(freigaben.value[f.feld] || '').replace(/^\/+|\/+$/g, '')
            return wert !== '' && !wert.startsWith('static/')
        })
})

/** Pfad eines Musters, auch wenn es mit Schema und Rechner eingetragen ist */
function musterPfad(muster) {
    const wert = String(muster || '').trim()
    return wert.replace(/^https?:\/\/[^/]+/i, '')
}

/** Adressmuster, die nicht zu den Freigaben passen, mit Vorschlag (E5) */
const musterAbweichungen = computed(() => {
    if (!freigaben.value) return []
    return [
        { feld: 'products_link', label: 'crm_fields.shopProductsLink', vorschlag: seitenMuster(freigaben.value.contentDir) },
        { feld: 'images_link', label: 'crm_fields.shopImagesLink', vorschlag: statischesMuster(freigaben.value.images) },
        { feld: 'thumbnails_link', label: 'crm_fields.shopThumbnailsLink', vorschlag: statischesMuster(freigaben.value.thumbnails) },
        { feld: 'downloads_link', label: 'crm_fields.shopDownloadsLink', vorschlag: statischesMuster(freigaben.value.downloads) },
    ]
        // ohne Übertragung der Medien richten sich deren Adressen nach dem
        // Webserver, nicht nach den Freigaben — kein Vorschlag
        .filter(muster => werte.media_transfer || muster.feld === 'products_link')
        .map(muster => ({ ...muster, ist: String(werte[muster.feld] || '').trim() }))
        .filter(muster => muster.vorschlag !== '' && musterPfad(muster.ist) !== muster.vorschlag)
})

/** Übernimmt die Vorschläge; gespeichert wird wie bei jeder Eingabe */
function musterUebernehmen() {
    musterAbweichungen.value.forEach(muster => { werte[muster.feld] = muster.vorschlag })
}

// Öffentlicher Signaturschlüssel dieser Installation — für alle HugoShops
// derselbe (dev/shop-php-signatur.md, S2)
const signaturSchluessel = ref('')
const signaturGeladen = ref(false)
const signaturKopiert = ref(false)

async function signaturLaden() {
    try {
        const antwort = await axios.post('/api/shop/', { action: 'getShopSigningKey' })
        signaturSchluessel.value = antwort.data?.success ? (antwort.data.payload?.public_key || '') : ''
    } catch {
        signaturSchluessel.value = ''
    } finally {
        signaturGeladen.value = true
    }
}

async function signaturKopieren() {
    try {
        await navigator.clipboard.writeText(signaturSchluessel.value)
        signaturKopiert.value = true
    } catch {
        // Ohne Zwischenablage (unsichere Verbindung): Feld markieren und von Hand kopieren
        signaturKopiert.value = false
    }
}

/** Rücksprungadresse für eBay in die Zwischenablage */
async function adresseKopieren(text) {
    try {
        await navigator.clipboard.writeText(text)
        toasts.success(t('ShopView.ebay.setup.copied'), { timer: 1500 })
    } catch {
        toasts.error(t('ShopView.kleinanzeigen.ad.copyFailed'))
    }
}

// ── eBay: Anmeldung ──

const { verbindet, verbinden } = useEbayConnect({
    channelId: () => props.channelId,
    onConnected: nachVerbinden,
    onError: text => toasts.error(text),
    onCancelled: () => toasts.warning(t('ShopView.ebay.setup.connectCancelled')),
})

/** Was für die Anmeldung noch fehlt, als Beschriftungen */
const zumVerbindenFehlt = computed(() => {
    if ('ebay' !== props.type) return []
    const leer = name => String(werte[name] || '').trim() === ''
    return [
        leer('client_id') && t('crm_fields.ebayClientId'),
        leer('client_secret') && !gesetzt.value.client_secret && t('crm_fields.ebayClientSecret'),
        leer('ru_name') && t('crm_fields.ebayRuName'),
        !props.ebayAcceptUrl && t('crm_fields.ebayPublicHost'),
    ].filter(Boolean)
})

/**
 * Meldet bei eBay an; vorher wird gespeichert, was noch aussteht
 *
 * Das Refresh-Token verschwindet dabei aus dem Feld: Systemadministratoren
 * sehen es dort, und das nächste Speichern schriebe sonst das alte über das
 * neue. Ein leeres Feld lässt das hinterlegte stehen.
 */
function mitEbayVerbinden() {
    return verbinden(async () => {
        clearTimeout(timer)
        timer = null
        await speichern()
        if (JSON.stringify(nutzdaten()) !== zuletzt) return false
        ohneSpeichern(() => { werte.refresh_token = '' })
        return true
    })
}

/** Ändert Werte, die das Backend schon kennt; offene Eingaben bleiben zu speichern */
function ohneSpeichern(aendern) {
    const gespeichert = JSON.stringify(nutzdaten()) === zuletzt
    aendern()
    if (gespeichert) zuletzt = JSON.stringify(nutzdaten())
}

async function nachVerbinden(ergebnis) {
    // „Rechnungen ab“ setzt das Backend beim ersten Verbinden — ohne die
    // Übernahme schriebe das nächste Speichern das leere Feld zurück
    ohneSpeichern(() => {
        werte.refresh_token = ''
        if (ergebnis.import_since) werte.import_since = ergebnis.import_since
    })
    gesetzt.value = { ...gesetzt.value, refresh_token: true }
    toasts.success(t('ShopView.ebay.setup.connectedShort', { konto: ergebnis.account || '—' }))
    freischaltungBeantragt.value = false
    await verkaeuferLaden()
}

// ── eBay: Richtlinien und Lagerorte des Verkäuferkontos ──

/** Antwort von getEbaySellerSetup, null = (noch) nicht geladen */
const verkaeufer = ref(null)
const verkaeuferLaedt = ref(false)
const verkaeuferFehler = ref('')
const lagerortEntsteht = ref(false)
const schaltetFrei = ref(false)
/** Eben beantragt: eBay nennt das Programm womöglich erst später als gewählt */
const freischaltungBeantragt = ref(false)

/** Dem Zugang fehlt das Recht, Richtlinien zu lesen oder freizuschalten: neu verbinden */
const rechtFehlt = computed(() => {
    const v = verkaeufer.value
    return Boolean(v) && (v.scope_missing || (v.policies_off && !v.can_opt_in && !v.policies_pending))
})

/** Felder, deren Auswahl aus dem eBay-Konto kommt */
const ebayFelder = computed(() => alleFelder.value.filter(feld => feld.ebayList))

/**
 * Aktive Mitarbeiter für die Rechnungen des Kanals (employee_login)
 *
 * Ein gespeichertes Login ohne aktiven Mitarbeiter bleibt als solches
 * erkennbar in der Liste.
 */
const mitarbeiter = computed(() => {
    const liste = (oserp.session?.company_config?.employees || [])
        .filter(m => m.login)
        .map(m => ({ value: m.login, title: m.name ? `${m.name} (${m.login})` : m.login }))
    const login = werte.employee_login
    if (login && !liste.some(m => m.value === login)) {
        liste.push({ value: login, title: t('ShopView.channelConfig.employeeUnknown', { login }) })
    }
    return liste
})

/**
 * Auswahllisten samt Mitarbeitern und denen aus dem eBay-Konto
 *
 * Ein gespeicherter Wert, den das Konto nicht kennt (Wechsel zwischen Sandbox
 * und Produktion), bleibt als solcher erkennbar in der Liste.
 */
const alleQuellen = computed(() => {
    const listen = {}
    ebayFelder.value.forEach(feld => {
        const eintraege = verkaeufer.value?.[feld.ebayList] || []
        const wert = werte[feld.name]
        listen[feld.ebayList] = wert && eintraege.length && !eintraege.some(e => e.value === wert)
            ? [...eintraege, { value: wert, title: t('ShopView.ebay.setup.sellerUnknown', { id: wert }) }]
            : eintraege
    })
    return { ...props.quellen, channelEmployees: mitarbeiter.value, ...listen }
})

/** Mit geladenen Einträgen wird aus dem Eingabefeld eine Auswahl */
function feldMitAuswahl(feld) {
    // Standardkategorie: Suche bei eBay statt einer Nummer von Hand
    if (feld.ebayCategory) {
        return {
            ...feld,
            fieldstyle: 'max-width: 60ch',
            komponente: EbayCategoryField,
            attrs: { channelId: props.channelId, market: ebayMarkt.value },
        }
    }
    return feld.ebayList && verkaeufer.value?.[feld.ebayList]?.length
        ? { ...feld, type: 'dynamic-select', source: feld.ebayList }
        : feld
}

/** Leer und ohne Fehler geladen: das gibt es im eBay-Konto noch nicht */
const listeLeer = liste => Boolean(verkaeufer.value) && !verkaeufer.value[liste]?.length && !verkaeufer.value.failed?.includes(liste)

const fehlendeRichtlinien = computed(() => ebayFelder.value
    .filter(feld => feld.ebayList !== 'locations' && listeLeer(feld.ebayList)))
const richtlinienDialog = ref(false)
/** Versandrichtlinie je Versandart, Stand der Eingabe; methodenNeu trägt eben angelegte dort ein */
const methodenRichtlinien = ref({ ...(props.settings.fulfillment_policies || {}) })
const methodenNeu = ref({})
/** Wofür im Kanal noch keine Versandrichtlinie steht: allgemein (id 0) und je aktive Versandart */
const versandOhneRichtlinie = computed(() => [
    ...(String(werte.fulfillment_policy_id || '').trim() === '' ? [{ id: 0, description: '' }] : []),
    ...props.shippingMethods.filter(m => WAHR.includes(m.active) && !methodenRichtlinien.value[m.id])
        .map(m => ({ id: Number(m.id), description: m.description })),
])
const kannRichtlinienAnlegen = computed(() => Boolean(verkaeufer.value?.can_opt_in) && !verkaeufer.value.policies_off
    && (versandOhneRichtlinie.value.length > 0 || fehlendeRichtlinien.value.length > 0))
const lagerortFehlt = computed(() => listeLeer('locations'))
const firmenadresse = computed(() => {
    const a = verkaeufer.value?.address || {}
    return [a.company, a.street1, a.street2, `${a.zipcode} ${a.city}`, a.country].filter(Boolean).join(', ')
})

async function verkaeuferLaden() {
    verkaeuferLaedt.value = true
    verkaeuferFehler.value = ''
    try {
        const antwort = await axios.post('/api/shop/', { action: 'getEbaySellerSetup', channel_id: props.channelId })
        if (!antwort.data?.success) {
            verkaeuferFehler.value = shopFehler(antwort.data, i18n, 'ShopView.errors.EBAY_API_ERROR').text
            return
        }
        verkaeufer.value = antwort.data.payload
        const meldungen = verkaeufer.value.errors || []
        if (meldungen.length) verkaeuferFehler.value = `${t('ShopView.errors.EBAY_API_ERROR')} (${meldungen.join(' | ')})`
    } catch (e) {
        verkaeuferFehler.value = shopFehler(e?.response?.data, i18n, 'ShopView.errors.EBAY_API_ERROR').text
    } finally {
        verkaeuferLaedt.value = false
    }
}

/** Geschäftsrichtlinien im eBay-Konto freischalten; danach zeigt die Karte den Stand */
async function richtlinienFreischalten() {
    schaltetFrei.value = true
    try {
        const antwort = await axios.post('/api/shop/', { action: 'optInEbayPolicies', channel_id: props.channelId })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.errors.EBAY_API_ERROR').text)
            return
        }
        freischaltungBeantragt.value = true
        await verkaeuferLaden()
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.errors.EBAY_API_ERROR').text)
    } finally {
        schaltetFrei.value = false
    }
}

async function lagerortAnlegen() {
    lagerortEntsteht.value = true
    try {
        const antwort = await axios.post('/api/shop/', { action: 'createEbayLocation', channel_id: props.channelId })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.errors.EBAY_API_ERROR').text)
            return
        }
        // Gespeichert wird wie bei jeder Eingabe (watch auf werte)
        werte.merchant_location_key = antwort.data.payload?.merchant_location_key || ''
        toasts.success(t('ShopView.ebay.setup.locationCreated'))
        await verkaeuferLaden()
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.errors.EBAY_API_ERROR').text)
    } finally {
        lagerortEntsteht.value = false
    }
}

/**
 * Standardrichtlinien angelegt: in die Felder eintragen (gespeichert wird wie
 * bei jeder Eingabe) und die Auswahl neu laden
 */
async function richtlinienAngelegt(angelegt) {
    angelegt.filter(r => !r.method_id).forEach(r => {
        const feld = ebayFelder.value.find(f => f.ebayList === r.list)
        if (feld) werte[feld.name] = r.value
    })
    methodenNeu.value = Object.fromEntries(angelegt.filter(r => r.method_id).map(r => [r.method_id, r.value]))
    toasts.success(t('ShopView.ebay.setup.standardPolicies.done'))
    await verkaeuferLaden()
    // eBay nennt eine eben angelegte Richtlinie womöglich erst später
    angelegt.forEach(({ list, value, title }) => {
        const eintraege = verkaeufer.value?.[list]
        if (eintraege && !eintraege.some(e => e.value === value)) eintraege.push({ value, title })
    })
}

if ('ebay' === props.type) {
    if (gesetzt.value.refresh_token) verkaeuferLaden()
    // Andere Umgebung oder anderer Marktplatz: die Listen gelten nicht mehr
    watch(() => [werte.environment, werte.marketplace_id], () => {
        verkaeufer.value = null
        verkaeuferFehler.value = ''
        freischaltungBeantragt.value = false
    })
}

// Nur HugoShops haben die HugoCMS-Gruppe
if (alleFelder.value.some(feld => feld.name === 'hugocms_url')) {
    signaturLaden()
}

/**
 * Prüft die Verbindung zu HugoCMS — mit Adresse und, falls eingetippt,
 * Schlüssel aus dem Formular; ein leeres Schlüsselfeld heißt: der
 * gespeicherte gilt
 */
async function hugocmsPruefen() {
    hugocmsPrueft.value = true
    hugocmsErgebnis.value = null
    freigaben.value = null
    siteBefunde.value = null
    siteFehler.value = ''
    try {
        const antwort = await axios.post('/api/shop/', {
            action: 'testShopHugoCms',
            channel_id: props.channelId,
            url: werte.hugocms_url || '',
            key: werte.hugocms_key || '',
            template_set: werte.template_set || '',
        })
        if (!antwort.data?.success) {
            hugocmsErgebnis.value = { art: 'error', zeilen: [antwort.data?.debug || antwort.data?.text || t('crm_fields.shopHugoCmsFailed')] }
            return
        }
        const stand = antwort.data.payload || {}
        hugocmsErgebnis.value = hugocmsBericht(stand)
        freigaben.value = !stand.grants_error && stand.grants ? stand.grants : null
        siteBefunde.value = Array.isArray(stand.site_checks) ? stand.site_checks : null
        siteApply.value = stand.site_apply || null
        siteFehler.value = stand.site_checks ? '' : (stand.site_checks_error || '')
    } catch (e) {
        hugocmsErgebnis.value = { art: 'error', zeilen: [e?.message || t('crm_fields.shopHugoCmsFailed')] }
    } finally {
        hugocmsPrueft.value = false
    }
}

/** Baustand von HugoCMS als Meldung: verbunden, kann bauen, letzter Lauf */
function hugocmsBericht(stand) {
    const zeilen = [t('crm_fields.shopHugoCmsOk')]
    let art = 'success'

    if (!stand.buildable) {
        zeilen.push(t('crm_fields.shopHugoCmsNotBuildable'))
        art = 'warning'
    } else if (stand.paused) {
        zeilen.push(t('crm_fields.shopHugoCmsPaused'))
        art = 'warning'
    }
    if (stand.running) {
        zeilen.push(t('crm_fields.shopHugoCmsRunning'))
    }

    // Freigaben: ohne sie schreibt der Lauf nichts (Aufträge ausgesetzt)
    if (stand.grants_error) {
        zeilen.push(stand.grants_error)
        art = 'error'
    } else if (stand.template_category_groups && stand.grants?.categoryGroups
        && stand.template_category_groups !== stand.grants.categoryGroups) {
        // Die Vorlagen lesen die Kategorieübersicht nur dort, wo der
        // Vorlagensatz sie erwartet
        zeilen.push(t('crm_fields.shopHugoCmsCategoryMismatch', {
            expected: stand.template_category_groups,
            granted: stand.grants.categoryGroups,
        }))
        if (art === 'success') art = 'warning'
    }

    // Signierte PHP-Dateien (Weiterleiter, 404-Seite): nimmt HugoCMS sie an?
    if (stand.signedPhp?.ready) {
        zeilen.push(stand.oserp_signing_key ? t('crm_fields.shopHugoCmsSignedReady') : t('crm_fields.shopHugoCmsSignedNoKey'))
    } else if (stand.signedPhp) {
        zeilen.push(stand.oserp_signing_key ? t('crm_fields.shopHugoCmsSignedMissing') : t('crm_fields.shopHugoCmsSignedNoKey'))
    }

    // Medien aus der Bibliothek (dev/shop-medienbibliothek.md): liefert der
    // Lauf sie mit, oder bleibt es beim Stand auf der Webseite (HugoCMS vor
    // 2026-10-15)?
    if (stand.media?.accepted) {
        zeilen.push(t('crm_fields.shopHugoCmsMediaReady'))
    } else if (stand.grants && !stand.grants_error) {
        zeilen.push(t('crm_fields.shopHugoCmsMediaMissing'))
        if (art === 'success') art = 'warning'
    }

    const letzter = stand.last
    if (letzter?.finishedAt) {
        const wann = new Date(letzter.finishedAt).toLocaleString()
        zeilen.push(letzter.success
            ? t('crm_fields.shopHugoCmsLastOk', { when: wann, seconds: letzter.seconds })
            : t('crm_fields.shopHugoCmsLastFailed', { when: wann, code: letzter.exitCode }))
    } else if (stand.buildable) {
        zeilen.push(t('crm_fields.shopHugoCmsNoBuild'))
    }

    return { art, zeilen }
}

defineExpose({ speichert })
</script>

<style scoped>
.adresse { padding: 2px 6px; border-radius: var(--oserp-radius-sm, 4px); background: var(--oserp-surface-2, rgba(0, 0, 0, 0.05)); word-break: break-all; }
</style>
