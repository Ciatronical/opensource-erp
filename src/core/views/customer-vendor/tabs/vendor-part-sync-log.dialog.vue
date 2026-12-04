<!-- src/core/views/customer-vendor/tabs/vendor-part-sync-log.dialog.vue -->
<!--
    Protokoll eines Artikelabgleichs: die Artikel des Laufs mit ihrem Ergebnis
    (geändert, unverändert, unbekannt, Fehler — seitenweise, nach Ergebnis
    gefiltert, Fehler zuerst) und das Protokoll des Läufers. Neben jeder
    Artikelnummer steht ein Knopf, der sie in die Zwischenablage kopiert.

    Geöffnet wird der Dialog in der Shop-Übersicht mit einem Klick auf den
    Lauf und am Lieferanten (Reiter „Belegabruf") über „Protokoll anzeigen" —
    dort auch für frühere Läufe und ohne Shop-Erweiterung. Solange der Lauf
    arbeitet, fragt der Dialog regelmäßig nach.

        <VendorPartSyncLogDialog v-model="offen" :sync-id="lauf.id" />
-->
<template>
    <v-dialog v-model="offen" max-width="1100" scrollable>
        <v-card>
            <v-card-title class="d-flex align-center bg-primary text-white py-2 px-3">
                <v-icon start>mdi-text-box-search-outline</v-icon>
                {{ t('VendorPartSync.logTitle', { vendor: sync?.vendor_name || '' }) }}
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" color="white" :aria-label="t('VendorPartSync.logClose')" @click="offen = false" />
            </v-card-title>

            <v-divider />

            <v-card-text class="vpl-body">
                <v-progress-linear v-if="!loaded" indeterminate color="primary" />

                <!-- Geänderte, unbekannte und fehlerhafte Artikel: seitenweise, nach Ergebnis gefiltert -->
                <v-chip-group v-if="itemsCount" v-model="itemsResult" mandatory selected-class="text-primary">
                    <v-chip v-for="filter in itemsFilters" :key="filter.value" :value="filter.value" size="small" variant="outlined" filter>
                        {{ filter.title }} ({{ filter.count }})
                    </v-chip>
                </v-chip-group>
                <v-table v-if="items.length" density="compact">
                    <thead>
                        <tr>
                            <th>{{ t('VendorPartSync.partnumber') }}</th>
                            <th>{{ t('VendorPartSync.description') }}</th>
                            <th>{{ t('VendorPartSync.change') }}</th>
                        </tr>
                    </thead>
                    <tbody>
                        <tr v-for="item in items" :key="item.id">
                            <td class="text-no-wrap">
                                <router-link v-if="item.parts_id" :to="{ name: 'article-edit', params: { id: item.parts_id } }">{{ item.partnumber }}</router-link>
                                <template v-else>{{ item.partnumber }}</template>
                                <!-- Artikelnummer in die Zwischenablage, etwa für die Suche im Portal des Lieferanten -->
                                <v-btn
                                    v-if="item.partnumber"
                                    :icon="copiedId === item.id ? 'mdi-check' : 'mdi-content-copy'"
                                    size="x-small"
                                    variant="text"
                                    density="comfortable"
                                    class="vpl-copy"
                                    :title="t('HelpPanel.copy')"
                                    :aria-label="t('HelpPanel.copy')"
                                    @click="copyPartnumber(item)"
                                />
                            </td>
                            <td>{{ item.description }}</td>
                            <td>
                                <span v-if="item.result === 'unknown'" class="text-warning">{{ t('VendorPartSync.itemUnknown') }}</span>
                                <span v-else-if="item.result === 'error'" class="text-error">{{ item.message }}</span>
                                <!-- Mit Hinweis, etwa „Beim Lieferanten nicht gefunden" -->
                                <span v-else-if="item.result === 'unchanged'" class="vpl-muted">{{ item.message || t('VendorPartSync.unchanged') }}</span>
                                <template v-else>
                                    <div v-for="line in changeLines(item.changes)" :key="line">{{ line }}</div>
                                </template>
                            </td>
                        </tr>
                    </tbody>
                </v-table>
                <div v-else-if="loaded" class="vpl-muted">
                    {{ itemsCount ? t('VendorPartSync.itemsNone') : t('VendorPartSync.logEmpty') }}
                </div>
                <v-pagination v-if="itemsPages > 1" v-model="itemsPage" :length="itemsPages" :total-visible="7" density="compact" size="small" />

                <!-- Protokoll des Läufers -->
                <div v-if="sync?.log" class="vpl-block">
                    <v-btn size="small" variant="text" :prepend-icon="logOpen ? 'mdi-chevron-up' : 'mdi-chevron-down'" @click="logOpen = !logOpen">
                        {{ t('VendorPartSync.log') }}
                    </v-btn>
                    <pre v-if="logOpen" ref="logBox" class="vpl-log">{{ sync.log }}</pre>
                </div>
            </v-card-text>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch, nextTick, onBeforeUnmount } from 'vue'
import { useI18n } from 'vue-i18n'
import { useVendorPartSync } from '@/core/composables/useVendorPartSync.js'
import * as alerts from '@/core/utils/alerts.js'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    /** Lauf, dessen Protokoll gezeigt wird (vendor_part_syncs.id) */
    syncId: { type: [Number, String], default: null },
})
const emit = defineEmits(['update:modelValue'])

const { t, te, n } = useI18n()
const api = useVendorPartSync()

const offen = computed({
    get: () => props.modelValue,
    set: (wert) => emit('update:modelValue', wert),
})

// Ein Abgleich läuft Stunden — hier genügt ein ruhiger Takt
const POLL_MS = 5000
const ITEMS_PER_PAGE = 25

const loaded = ref(false)
const sync = ref(null)
const items = ref([])
const itemsTotal = ref(0)
const itemsCounts = ref({})
const itemsPage = ref(1)
// Filter der Artikelliste: '' = alle, sonst updated, unchanged, unknown oder error
const itemsResult = ref('')
const logOpen = ref(false)
const logBox = ref(null)
let timer = null

// Anzahl je Ergebnis aus der Liste selbst (Läufe von früher haben unveränderte
// Artikel nur gezählt), Seiten aus der Anzahl zum gewählten Filter
const itemsCount = computed(() => ['updated', 'unchanged', 'unknown', 'error'].reduce((summe, result) => summe + (itemsCounts.value[result] || 0), 0))
const itemsPages = computed(() => Math.ceil(itemsTotal.value / ITEMS_PER_PAGE))
const itemsFilters = computed(() => [
    { value: '', title: t('VendorPartSync.itemsAll'), count: itemsCount.value },
    { value: 'updated', title: sync.value?.dry_run ? t('VendorPartSync.wouldChange') : t('VendorPartSync.changed'), count: itemsCounts.value.updated || 0 },
    { value: 'unchanged', title: t('VendorPartSync.unchanged'), count: itemsCounts.value.unchanged || 0 },
    { value: 'unknown', title: t('VendorPartSync.unknown'), count: itemsCounts.value.unknown || 0 },
    { value: 'error', title: t('VendorPartSync.errors'), count: itemsCounts.value.error || 0 },
])

function money(value) {
    return value === null || value === undefined ? '–' : n(Number(value), { minimumFractionDigits: 2, maximumFractionDigits: 2 })
}

// Aus {"sellprice": {"old": 10, "new": 12}, "available": {...}} lesbare Zeilen
function changeLines(changes) {
    const zeilen = []
    for (const [feld, wert] of Object.entries(changes || {})) {
        if (['sellprice', 'listprice', 'lastcost'].includes(feld)) {
            const alt = Number(wert.old), neu = Number(wert.new)
            const prozent = alt ? ` (${neu >= alt ? '+' : ''}${n(100 * (neu - alt) / alt, { maximumFractionDigits: 1 })} %)` : ''
            zeilen.push(`${t('VendorPartSync.field_' + feld)}: ${money(wert.old)} → ${money(wert.new)}${prozent}`)
        } else if (feld === 'price_unit') {
            // Preis des Lieferanten je Meter o. Ä., auf die Einheit des Artikels umgerechnet
            zeilen.push(t('VendorPartSync.priceConverted', { quantity: n(Number(wert.quantity)), unit: wert.unit, factor: n(Number(wert.factor), { maximumFractionDigits: 5 }) }))
        } else if (feld === 'available') {
            zeilen.push(wert.new ? t('VendorPartSync.nowAvailable') : t('VendorPartSync.nowUnavailable'))
        } else if (feld.startsWith('ext_')) {
            zeilen.push(t('VendorPartSync.extChanged', { field: te('VendorPartSync.field_' + feld) ? t('VendorPartSync.field_' + feld) : feld.slice(4) }))
        } else {
            zeilen.push(`${te('VendorPartSync.field_' + feld) ? t('VendorPartSync.field_' + feld) : feld}: ${wert.old ?? '–'} → ${wert.new ?? '–'}`)
        }
    }
    return zeilen
}

// Zeile, deren Artikelnummer zuletzt kopiert wurde — ihr Knopf zeigt kurz den Haken
const copiedId = ref(null)
let copiedTimer = null

/** Artikelnummer der Zeile in die Zwischenablage */
async function copyPartnumber(item) {
    try {
        await navigator.clipboard.writeText(item.partnumber)
        copiedId.value = item.id
        toasts.success(t('HelpPanel.copied'))
        clearTimeout(copiedTimer)
        copiedTimer = setTimeout(() => { copiedId.value = null }, 2000)
    } catch (e) {
        alerts.error(e.message)
    }
}

function stopPolling() {
    clearTimeout(timer)
    timer = null
}

// Nur die jüngste Anfrage zählt: Blättern und das regelmäßige Nachfragen überholen sich sonst
let loadNr = 0

async function load() {
    stopPolling()
    if (!offen.value || !props.syncId) return
    const nr = ++loadNr
    try {
        const stand = await api.fetchLog(props.syncId, {
            items_page: itemsPage.value,
            items_per_page: ITEMS_PER_PAGE,
            items_result: itemsResult.value,
        })
        if (nr !== loadNr) return
        sync.value = stand.sync || null
        items.value = stand.items || []
        itemsTotal.value = stand.items_total || 0
        // Ohne Einträge kommt aus PHP eine leere Liste statt eines Objekts
        itemsCounts.value = Array.isArray(stand.items_counts) ? {} : (stand.items_counts || {})
        loaded.value = true
        // Weniger Einträge als gedacht: auf die letzte Seite zurück, der Watcher lädt sie
        if (itemsPage.value > Math.max(1, itemsPages.value)) {
            itemsPage.value = Math.max(1, itemsPages.value)
            return
        }
        // Solange der Lauf arbeitet, regelmäßig nachfragen; danach hört es von selbst auf
        if (offen.value && sync.value?.active) timer = setTimeout(load, POLL_MS)
    } catch (e) {
        if (nr !== loadNr) return
        alerts.error(e.message)
        offen.value = false
    }
}

// Öffnen oder anderer Lauf: von vorn; Schließen beendet das Nachfragen
watch([offen, () => props.syncId], ([istOffen]) => {
    stopPolling()
    if (!istOffen) return
    loaded.value = false
    sync.value = null
    items.value = []
    itemsCounts.value = {}
    itemsTotal.value = 0
    logOpen.value = false
    itemsResult.value = ''
    itemsPage.value = 1
    load()
})

// Blättern und Filtern; ein anderer Filter beginnt auf Seite 1
watch(itemsPage, () => { if (loaded.value) load() })
watch(itemsResult, () => {
    if (!loaded.value) return
    if (itemsPage.value === 1) load()
    else itemsPage.value = 1
})

// Protokoll am Ende halten, solange der Lauf schreibt
watch(() => sync.value?.log, async () => {
    if (!logOpen.value || !sync.value?.active) return
    await nextTick()
    if (logBox.value) logBox.value.scrollTop = logBox.value.scrollHeight
})

onBeforeUnmount(() => {
    stopPolling()
    clearTimeout(copiedTimer)
})
</script>

<style scoped>
.vpl-body {
    padding: var(--oserp-gap);
}
.vpl-block {
    margin-top: var(--oserp-gap);
}
.vpl-copy {
    margin-left: var(--oserp-gap-xs);
}
.vpl-muted {
    color: var(--oserp-text-muted);
    font-size: 0.8125rem;
}
.vpl-log {
    max-height: 22rem;
    overflow: auto;
    margin-top: var(--oserp-gap-xs);
    padding: var(--oserp-gap-sm);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface-soft);
    font-size: 0.75rem;
    white-space: pre-wrap;
    word-break: break-word;
}
</style>
