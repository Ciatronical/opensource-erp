<!-- src/features/shop/views/shop.sales.vue -->
<!--
    Verkaufte Artikel: welche Artikel über die Verkaufskanäle wie oft verkauft
    wurden und was sie heute kosten.

    Gezählt wird in der Datenbank (getShopSoldParts): Positionen der Rechnungen
    aus den Verkaufskanälen und Verkäufe über Kleinanzeigen ohne Rechnung,
    ohne stornierte Bestellungen und ohne Versandartikel. Der aktuelle Preis
    ist der Bruttopreis in den Kanälen, in denen der Artikel heute angeboten
    wird — unterscheiden sich die Kanäle, steht die Spanne da.

    Recht: shop_order oder edit_shop_config — wie die Bestellungen.
-->
<template>
    <NavbarView />
    <v-container fluid>

        <PageHeader
            :title="t('ShopView.sales.title')"
            :subtitle="t('ShopView.sales.subtitle')"
            :back-to="{ name: 'shop-overview' }"
            :back-label="t('ShopView.menu.title')"
        >
            <template #actions>
                <v-btn variant="text" size="small" :loading="shop.loading.value" @click="laden">
                    <v-icon start>mdi-refresh</v-icon>
                    {{ t('ShopView.common.reload') }}
                </v-btn>
            </template>
        </PageHeader>

        <v-alert v-if="shop.error.value" type="error" variant="tonal" density="compact" class="verkauf__meldung">
            {{ shop.error.value }}
        </v-alert>

        <SectionCard :title="t('ShopView.sales.title')" icon="mdi-chart-box-outline" plain>
            <div class="verkauf__filter">
                <v-row density="compact">
                    <v-col cols="12" sm="4" md="3">
                        <v-select
                            v-model="channel_id"
                            :items="kanalAuswahl"
                            :label="t('ShopView.sales.channel')"
                            @update:model-value="laden"
                        />
                    </v-col>
                    <v-col cols="12" sm="4" md="3">
                        <v-select
                            v-model="days"
                            :items="zeitraumAuswahl"
                            :label="t('ShopView.sales.period')"
                            @update:model-value="laden"
                        />
                    </v-col>
                    <v-col cols="12" sm="4" md="6">
                        <v-text-field
                            v-model="suche"
                            :label="t('ShopView.sales.search')"
                            prepend-inner-icon="mdi-magnify"
                            clearable
                        />
                    </v-col>
                </v-row>
            </div>

            <v-data-table
                :headers="spalten"
                :items="artikel"
                :search="suche || ''"
                :loading="shop.loading.value"
                :no-data-text="t('ShopView.sales.empty')"
                density="compact"
                items-per-page="25"
                item-value="parts_id"
                class="verkauf__zeilen"
                @click:row="(_, { item }) => artikelOeffnen(item)"
            >
                <template #item.channels="{ item }">
                    <v-chip v-for="kanal in item.channels" :key="kanal.channel_id" size="x-small" variant="tonal" class="verkauf__kanal">
                        {{ kanal.name }}
                    </v-chip>
                </template>
                <template #item.qty="{ item }">
                    <span class="text-no-wrap">{{ menge(item.qty) }} {{ item.unit }}</span>
                </template>
                <template #item.last_sold="{ item }">
                    {{ datum(item.last_sold) }}
                </template>
                <template #item.price_min="{ item }">
                    <span class="text-no-wrap" :class="{ 'verkauf__preis--stamm': !item.offered }">
                        {{ preis(item) }}
                    </span>
                    <v-tooltip v-if="!item.offered" location="top">
                        <template #activator="{ props }">
                            <v-icon v-bind="props" size="small" class="verkauf__hinweis">mdi-information-outline</v-icon>
                        </template>
                        {{ t('ShopView.sales.notOffered') }}
                    </v-tooltip>
                </template>
                <template #item.onhand="{ item }">
                    {{ menge(item.onhand) }}
                </template>
                <template #item.aktionen="{ item }">
                    <v-btn
                        icon="mdi-open-in-new"
                        variant="text"
                        size="small"
                        :title="t('ShopView.sales.openPart')"
                        @click.stop="artikelOeffnen(item)"
                    />
                </template>
            </v-data-table>
        </SectionCard>

    </v-container>
</template>

<script setup>
import { ref, computed, onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { useShop } from '@/features/shop/composables/useShop.js'

const { t } = useI18n()
const router = useRouter()
const shop = useShop()

const artikel = ref([])
const suche = ref('')
/** 0 = alle Verkaufskanäle */
const channel_id = ref(0)
/** Verkäufe der letzten n Tage, 0 = gesamter Zeitraum */
const days = ref(0)
/** Kanäle, über die verkauft wurde — aus den Antworten gesammelt, damit die Auswahl beim Filtern nicht schrumpft */
const sales_channel_shop = ref(new Map())

const ZEITRAEUME = [30, 90, 365]

const kanalAuswahl = computed(() => [
    { value: 0, title: t('ShopView.sales.allChannels') },
    ...[...sales_channel_shop.value.values()].map(kanal => ({ value: kanal.channel_id, title: kanal.name })),
])

const zeitraumAuswahl = computed(() => [
    { value: 0, title: t('ShopView.sales.allTime') },
    ...ZEITRAEUME.map(n => ({ value: n, title: t('ShopView.sales.lastDays', { n }) })),
])

const spalten = computed(() => [
    { title: t('ShopView.sales.partnumber'), key: 'partnumber' },
    { title: t('ShopView.sales.description'), key: 'description' },
    { title: t('ShopView.sales.channels'), key: 'channels', sortable: false },
    { title: t('ShopView.sales.orders'), key: 'orders', align: 'end' },
    { title: t('ShopView.sales.qty'), key: 'qty', align: 'end' },
    { title: t('ShopView.sales.lastSold'), key: 'last_sold' },
    { title: t('ShopView.sales.price'), key: 'price_min', align: 'end' },
    { title: t('ShopView.sales.onhand'), key: 'onhand', align: 'end' },
    { title: '', key: 'aktionen', sortable: false, align: 'end' },
])

/** PostgreSQL liefert Wahrheitswerte je nach Weg als 't' oder als Boolean */
function istWahr(wert) {
    return wert === true || wert === 't' || wert === '1' || wert === 1
}

/** JSON-Spalten kommen als Text */
function alsListe(wert) {
    if (Array.isArray(wert)) return wert
    try {
        const liste = JSON.parse(wert || '[]')
        return Array.isArray(liste) ? liste : []
    } catch {
        return []
    }
}

function datum(wert) {
    if (!wert) return ''
    const d = new Date(wert)
    return isNaN(d) ? String(wert) : d.toLocaleDateString()
}

/** Mengen ohne überflüssige Nachkommastellen */
function menge(wert) {
    return Number(wert || 0).toLocaleString(undefined, { maximumFractionDigits: 3 })
}

function betrag(wert) {
    return Number(wert || 0).toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })
}

/** Aktueller Bruttopreis; unterscheiden sich die Kanäle, die Spanne */
function preis(zeile) {
    const spanne = zeile.price_max > zeile.price_min
        ? `${betrag(zeile.price_min)} – ${betrag(zeile.price_max)}`
        : betrag(zeile.price_min)
    return `${spanne} ${zeile.currency || ''}`.trim()
}

function artikelOeffnen(zeile) {
    if (!zeile?.parts_id) return

    router.push({ name: 'article-edit', params: { id: zeile.parts_id } })
}

async function laden() {
    const zeilen = (await shop.fetchSoldParts({ channel_id: channel_id.value, days: days.value }))?.results ?? []
    // Zahlen als Zahlen, damit die Tabelle richtig sortiert
    artikel.value = zeilen.map(zeile => ({
        ...zeile,
        channels: alsListe(zeile.channels),
        orders: Number(zeile.orders),
        qty: Number(zeile.qty),
        onhand: Number(zeile.onhand || 0),
        price_min: Number(zeile.price_min || 0),
        price_max: Number(zeile.price_max || 0),
        offered: istWahr(zeile.offered),
    }))
    const kanaele = new Map(sales_channel_shop.value)
    artikel.value.forEach(zeile => zeile.channels.forEach(kanal => kanaele.set(kanal.channel_id, kanal)))
    sales_channel_shop.value = kanaele
}

onMounted(laden)
</script>

<style scoped>
.verkauf__meldung {
    margin-bottom: var(--oserp-gap);
}
.verkauf__filter {
    padding: var(--oserp-gap) var(--oserp-gap-lg);
}
/* Die ganze Zeile öffnet den Artikel */
.verkauf__zeilen :deep(tbody tr) {
    cursor: pointer;
}
.verkauf__kanal {
    margin-inline-end: var(--oserp-gap-xs);
}
.verkauf__preis--stamm,
.verkauf__hinweis {
    color: var(--oserp-text-muted);
}
.verkauf__hinweis {
    margin-inline-start: var(--oserp-gap-xs);
}
</style>
