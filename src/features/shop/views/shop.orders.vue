<!-- src/features/shop/views/shop.orders.vue -->
<!--
    Bestellungen aus den Verkaufskanälen (HugoShop und eBay), mit Zahlungsstand,
    Bestellstatus und Lieferstatus (dev/shop-bestellstatus.md). Beide Status
    leitet die Datenbank ab (shop_order_state); ein Klick auf den Chip setzt
    ihn von Hand oder gibt ihn an die Automatik zurück.

    Der zweite Reiter zeigt die schwebenden PayPal-Zahlungen. Solange niemand
    hinsieht, bleibt eine schwebende Zahlung offen stehen — das ist der Ort,
    an dem jemand hinsieht.
-->
<template>
    <NavbarView />
    <v-container fluid>

        <PageHeader
            :title="t('ShopView.orders.title')"
            :back-to="{ name: 'shop-overview' }"
            :back-label="t('ShopView.menu.title')"
        />

        <v-alert v-if="shop.error.value" type="error" variant="tonal" density="compact" class="mb-3">
            {{ shop.error.value }}
        </v-alert>

        <v-tabs v-model="reiter" class="mb-3">
            <v-tab value="orders">{{ t('ShopView.orders.title') }}</v-tab>
            <v-tab value="pending">
                {{ t('ShopView.payments.title') }}
                <v-badge v-if="schwebende.length" :content="schwebende.length" color="warning" inline />
            </v-tab>
        </v-tabs>

        <v-window v-model="reiter">

            <!-- Bestellungen -->
            <v-window-item value="orders">
                <v-row align="center" class="mb-2">
                    <v-col cols="12" sm="5" md="3">
                        <v-text-field
                            v-model="rechnungsnummer"
                            :label="t('ShopView.orders.searchInvnumber')"
                            prepend-inner-icon="mdi-magnify"
                            variant="outlined"
                            density="compact"
                            hide-details
                            clearable
                            @update:model-value="sucheGeaendert"
                            @keyup.enter="bestellungenLaden"
                        />
                    </v-col>
                    <v-col cols="auto">
                        <v-checkbox
                            v-model="nurOffene"
                            :label="t('ShopView.orders.onlyUnpaid')"
                            density="compact"
                            hide-details
                            @update:model-value="bestellungenLaden"
                        />
                    </v-col>
                    <v-col cols="auto">
                        <v-checkbox
                            v-model="nurOffeneLieferung"
                            :label="t('ShopView.orders.onlyOpenDelivery')"
                            density="compact"
                            hide-details
                            @update:model-value="bestellungenLaden"
                        />
                    </v-col>
                    <v-col cols="auto">
                        <v-btn variant="text" size="small" :loading="shop.loading.value" @click="bestellungenLaden">
                            <v-icon start>mdi-refresh</v-icon>
                            {{ t('ShopView.common.reload') }}
                        </v-btn>
                    </v-col>
                </v-row>

                <v-data-table
                    :headers="spalten"
                    :items="bestellungen"
                    :loading="shop.loading.value"
                    :no-data-text="t('ShopView.orders.empty')"
                    density="compact"
                    items-per-page="25"
                    class="bestellzeilen"
                    @click:row="(_, { item }) => rechnungOeffnen(item)"
                >
                    <template #item.transdate="{ item }">
                        {{ datum(item.transdate) }}
                    </template>
                    <template #item.customer="{ item }">
                        {{ item.customer }}
                        <v-chip v-if="istWahr(item.guest)" size="x-small" variant="tonal" class="ml-1">
                            {{ t('ShopView.orders.guest') }}
                        </v-chip>
                    </template>
                    <template #item.amount="{ item }">
                        {{ betrag(item.amount) }} {{ item.currency }}
                    </template>
                    <template #item.channel_name="{ item }">
                        <span class="text-no-wrap">{{ item.channel_name }}</span>
                    </template>
                    <template #item.payment_status="{ item }">
                        <v-chip v-if="item.ebay_order_id" color="success" size="small" variant="tonal">
                            {{ t('ShopView.orders.paidViaEbay') }}
                        </v-chip>
                        <v-chip v-else :color="zahlungFarbe(item)" size="small" variant="tonal">
                            {{ zahlungText(item) }}
                        </v-chip>
                    </template>
                    <!-- Bestell- und Lieferstatus: Klick öffnet die Auswahl; das Chip
                         hält den Klick an, damit die Zeile nicht die Rechnung öffnet -->
                    <template v-for="art in statusArten" :key="art.kind" #[art.slot]="{ item }">
                        <ShopOrderStatusChip
                            :kind="art.kind"
                            :item="item"
                            :loading="speichert === `${item.ar_id}:${art.kind}`"
                            @set="status => statusSetzen(item, art.kind, status)"
                        />
                    </template>
                    <template #item.aktionen="{ item }">
                        <v-btn
                            icon="mdi-open-in-new"
                            variant="text"
                            size="small"
                            :title="t('ShopView.orders.openInvoice')"
                            @click.stop="rechnungOeffnen(item)"
                        />
                    </template>
                </v-data-table>
            </v-window-item>

            <!-- Schwebende Zahlungen -->
            <v-window-item value="pending">
                <v-alert type="info" variant="tonal" density="compact" class="mb-3">
                    {{ t('ShopView.payments.explain') }}
                </v-alert>

                <v-row align="center" class="mb-2">
                    <v-col cols="auto">
                        <v-btn
                            color="primary"
                            variant="tonal"
                            size="small"
                            :loading="abgleichLaeuft"
                            :disabled="!schwebende.length"
                            @click="abgleichen"
                        >
                            <v-icon start>mdi-sync</v-icon>
                            {{ t('ShopView.payments.reconcile') }}
                        </v-btn>
                    </v-col>
                    <v-col cols="auto">
                        <v-btn variant="text" size="small" @click="schwebendeLaden">
                            <v-icon start>mdi-refresh</v-icon>
                            {{ t('ShopView.common.reload') }}
                        </v-btn>
                    </v-col>
                </v-row>

                <v-data-table
                    :headers="spaltenSchwebend"
                    :items="schwebende"
                    :loading="shop.loading.value"
                    :no-data-text="t('ShopView.payments.empty')"
                    density="compact"
                >
                    <template #item.payment_mtime="{ item }">
                        {{ datum(item.payment_mtime) }}
                    </template>
                    <template #item.amount="{ item }">
                        {{ betrag(item.amount) }}
                    </template>
                </v-data-table>

                <v-card v-if="abgleichErgebnis.length" variant="outlined" class="mt-4">
                    <v-card-title class="text-subtitle-1">{{ t('ShopView.payments.result') }}</v-card-title>
                    <v-list density="compact">
                        <v-list-item v-for="(zeile, i) in abgleichErgebnis" :key="i">
                            <v-list-item-title>
                                {{ zeile.invnumber }} — {{ zeile.result }}
                                <span v-if="zeile.detail" class="text-caption text-medium-emphasis">
                                    ({{ zeile.detail }})
                                </span>
                            </v-list-item-title>
                        </v-list-item>
                    </v-list>
                    <v-card-text class="text-caption">{{ t('ShopView.payments.bookingHint') }}</v-card-text>
                </v-card>
            </v-window-item>

        </v-window>
    </v-container>
</template>

<script setup>
import { ref, computed, onMounted, onBeforeUnmount } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import PageHeader from '@/core/components/layout/page-header.vue'
import { useShop } from '@/features/shop/composables/useShop.js'
import * as toasts from '@/core/utils/toasts.js'
import ShopOrderStatusChip from '@/features/shop/components/shop-order-status.chip.vue'

const { t } = useI18n()
const router = useRouter()
const shop = useShop()

const reiter = ref('orders')
const nurOffene = ref(false)
const nurOffeneLieferung = ref(false)
/** Suchfeld: Teil einer Rechnungsnummer; das Leeren des Felds liefert null */
const rechnungsnummer = ref('')
/** Welcher Chip gerade speichert: "<ar_id>:<kind>" */
const speichert = ref('')
const bestellungen = ref([])
const schwebende = ref([])
const abgleichErgebnis = ref([])
const abgleichLaeuft = ref(false)

const spalten = computed(() => [
    { title: t('ShopView.orders.invnumber'), key: 'invnumber' },
    { title: t('ShopView.orders.date'), key: 'transdate' },
    { title: t('ShopView.orders.customer'), key: 'customer' },
    { title: t('ShopView.orders.positions'), key: 'positions', align: 'end' },
    { title: t('ShopView.orders.amount'), key: 'amount', align: 'end' },
    { title: t('ShopView.orders.channel'), key: 'channel_name' },
    { title: t('ShopView.orders.payment'), key: 'payment_status' },
    { title: t('ShopView.orders.orderStatus'), key: 'order_status' },
    { title: t('ShopView.orders.deliveryStatus'), key: 'delivery_status' },
    { title: '', key: 'aktionen', sortable: false, align: 'end' },
])

/** Die beiden Status-Spalten; Werte und Farben in shopOrderStatus.js */
const statusArten = [
    { kind: 'order', slot: 'item.order_status' },
    { kind: 'delivery', slot: 'item.delivery_status' },
]

const spaltenSchwebend = computed(() => [
    { title: t('ShopView.orders.invnumber'), key: 'invnumber' },
    { title: t('ShopView.orders.customer'), key: 'customer' },
    { title: t('ShopView.orders.amount'), key: 'amount', align: 'end' },
    { title: t('ShopView.payments.since'), key: 'payment_mtime' },
    { title: t('ShopView.payments.reason'), key: 'payment_reason' },
])

/** PostgreSQL liefert Wahrheitswerte je nach Weg als 't' oder als Boolean */
function istWahr(wert) {
    return wert === true || wert === 't' || wert === '1' || wert === 1
}

/** Datum in der Schreibweise der Oberfläche — formatiert wird in Vue, nicht im Backend */
function datum(wert) {
    if (!wert) return ''
    const d = new Date(wert)
    return isNaN(d) ? String(wert) : d.toLocaleDateString()
}

function betrag(wert) {
    const zahl = Number(wert)
    return isNaN(zahl) ? String(wert ?? '') : zahl.toLocaleString(undefined, {
        minimumFractionDigits: 2, maximumFractionDigits: 2,
    })
}

/**
 * Zahlungsstand einer Bestellung
 *
 * Bezahlt gilt wie für Filter und Bestellstatus (is_paid aus
 * shop_order_state): PayPal COMPLETED, gebuchte Zahlungen, die den Betrag
 * decken — etwa eine Überweisung —, oder eBay. Erst wenn das nicht zutrifft,
 * zählt, was PayPal sonst gemeldet hat.
 */
function zahlungStand(zeile) {
    if (istWahr(zeile.is_paid)) return 'paid'
    if (zeile.payment_status === 'PENDING') return 'pending'
    if (zeile.payment_status && zeile.payment_status !== 'COMPLETED') return 'failed'
    return 'open'
}

function zahlungFarbe(zeile) {
    return { paid: 'success', pending: 'warning', failed: 'error' }[zahlungStand(zeile)] || 'default'
}

function zahlungText(zeile) {
    return t(`ShopView.payments.${zahlungStand(zeile)}`)
}

function rechnungOeffnen(zeile) {
    if (!zeile?.ar_id) return

    router.push({ name: 'faktura-invoice-view', params: { id: zeile.ar_id } })
}

/** Wartezeit nach der letzten Eingabe im Suchfeld, in Millisekunden */
const SUCHE_WARTEZEIT = 300
let sucheWartet = null
/** Zählt die Abrufe: eine überholte Antwort überschreibt die neuere nicht */
let abruf = 0

async function bestellungenLaden() {
    clearTimeout(sucheWartet)
    const dieser = ++abruf
    const antwort = await shop.fetchOrders({
        open: nurOffene.value,
        open_delivery: nurOffeneLieferung.value,
        invnumber: (rechnungsnummer.value ?? '').trim(),
    })
    if (dieser === abruf) {
        bestellungen.value = antwort?.results ?? []
    }
}

/** Sucht, sobald die Eingabe kurz ruht — nicht bei jedem Tastendruck */
function sucheGeaendert() {
    clearTimeout(sucheWartet)
    sucheWartet = setTimeout(bestellungenLaden, SUCHE_WARTEZEIT)
}

/**
 * Setzt einen Status von Hand ('' = zurück an die Automatik)
 *
 * Die Antwort bringt den neuen Stand beider Status — der Bestellstatus hängt
 * vom Lieferstatus ab — und ob eine Mail an den Kunden ging.
 */
async function statusSetzen(zeile, kind, status) {
    speichert.value = `${zeile.ar_id}:${kind}`
    try {
        const stand = await shop.setOrderStatus(zeile.ar_id, kind, status)
        if (shop.error.value || !stand) {
            return
        }
        Object.assign(zeile, {
            order_status: stand.order_status, order_auto: stand.order_auto, order_manual: stand.order_manual,
            delivery_status: stand.delivery_status, delivery_auto: stand.delivery_auto, delivery_manual: stand.delivery_manual,
        })
        if (stand.mail === 'sent') {
            toasts.success(t('ShopView.orders.mailSent'))
        } else if (stand.mail === 'failed') {
            toasts.warning(t('ShopView.orders.mailFailed'))
        } else {
            toasts.success(t('ShopView.orders.statusSaved'))
        }
    } finally {
        speichert.value = ''
    }
}

async function schwebendeLaden() {
    schwebende.value = (await shop.fetchPendingPayments())?.results ?? []
}

async function abgleichen() {
    abgleichLaeuft.value = true
    try {
        abgleichErgebnis.value = (await shop.reconcilePayments())?.results ?? []
        await schwebendeLaden()
    } finally {
        abgleichLaeuft.value = false
    }
}

onMounted(async () => {
    await bestellungenLaden()
    await schwebendeLaden()
})

onBeforeUnmount(() => clearTimeout(sucheWartet))
</script>

<style scoped>
/* Die ganze Zeile öffnet die Rechnung */
.bestellzeilen :deep(tbody tr) {
    cursor: pointer;
}
</style>
