<!-- src/features/shop/views/shop.channels.vue -->
<!--
    Verkaufskanäle: eigene Ansicht im Shop-Menü (dev/shop-mehrere-kanaele.md).

    Je Kanal Preisvorgaben, Freigrenze, Lieferländer und — aufklappbar — die
    Einstellungen der Instanz: Webseite, Shop-Schlüssel, PayPal, HugoCMS beim
    HugoShop, Zugang und Richtlinien beim eBay-Kanal. Dazu Kanäle anlegen und
    löschen. Die Karte selbst ist shop-channels.config.vue; bis hierher stand
    sie in der Firmenkonfiguration (Reiter Shop).

    Recht: edit_shop_config — wie die Kanal-API (getShopChannels und Co.).
-->
<template>
    <NavbarView />
    <!-- Seitennavigation wie in der Firmenkonfiguration (shop-nav-layout.vue):
         „Neuer Verkaufskanal“ und jeder Kanal als Sprungziel -->
    <ShopNavLayout :ziele="darf ? ziele : []">
        <template #kopf>
            <v-row align="center" class="mb-3">
                <v-col>
                    <h1 class="text-h5">
                        <v-icon start>mdi-store-cog</v-icon>
                        {{ t('ShopView.channelConfig.title') }}
                    </h1>
                </v-col>
                <v-col cols="auto">
                    <v-btn variant="text" size="small" @click="router.push({ name: 'shop-overview' })">
                        <v-icon start>mdi-arrow-left</v-icon>
                        {{ t('ShopView.menu.title') }}
                    </v-btn>
                </v-col>
            </v-row>
        </template>

        <v-alert v-if="!darf" type="warning" variant="tonal" density="compact">
            {{ t('ShopView.errors.NO_PERMISSION') }}
        </v-alert>

        <!-- ?channel=… (Kennzahlen der Übersicht): diesen Kanal öffnen;
             ?new=… (etwa „eBay-Kanal anlegen“): Art im Feld „Neuer Verkaufskanal“ vorwählen -->
        <ShopChannelsConfig
            v-else
            ref="kanaele"
            :mit-ueberschrift="false"
            :fokus="Number(route.query.channel) || 0"
            :neue-art="String(route.query.new || '')"
        />
    </ShopNavLayout>
    <!-- Hilfsanzeige für Felder mit Langfassung der Hilfe (field.help), etwa
         die Adressmuster der Shop-Webseite -->
    <help-panel />
</template>

<script setup>
import { ref, computed, onBeforeUnmount } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRoute, useRouter } from 'vue-router'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import HelpPanel from '@/core/components/layout/help-panel.vue'
import { useHelpPanel } from '@/core/composables/useHelpPanel.js'
import ShopNavLayout from '../components/shop-nav-layout.vue'
import ShopChannelsConfig from '../components/shop-channels.config.vue'
import { oserpStore } from '@/core/stores/oserp.store.js'

const { t } = useI18n()
const router = useRouter()
const route = useRoute()
const oserp = oserpStore()

/** Ohne das Recht lehnt die Kanal-API ab — die Seite sagt es gleich */
const darf = computed(() => oserp.checkPermission('edit_shop_config'))

// Der Zustand der Hilfsanzeige gilt für die ganze Anwendung — beim Verlassen
// schließen, sonst stünde der Text in der nächsten Ansicht mit Hilfsanzeige
const { schliessen: hilfeSchliessen } = useHelpPanel()
onBeforeUnmount(hilfeSchliessen)

// ── Seitennavigation ──

/** Kanalkomponente: nennt ihre Kanäle mit Sprungziel (gliederung) */
const kanaele = ref(null)

/** Sprungziele: „Neuer Verkaufskanal“, dann jeder Kanal in der gezeigten Reihenfolge */
const ziele = computed(() => {
    // Nie leer: sonst wechselte der Aufbau der Seite, sobald die Kanäle geladen
    // sind, und die Kanalkomponente würde dabei neu aufgebaut
    const gliederung = kanaele.value?.gliederung || []
    return [
        { id: 'kanal-neu', title: t('ShopView.channelConfig.newChannel').replace(/:\s*$/, ''), icon: 'mdi-plus' },
        ...gliederung.map(k => ({ id: k.id, title: k.title, icon: k.icon, inaktiv: !k.active })),
    ]
})
</script>
