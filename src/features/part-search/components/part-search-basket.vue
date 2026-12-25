<!-- src/features/part-search/components/part-search-basket.vue -->
<!--
    Bestellkorb der Online-Teilesuche: übernommene Teile je Lieferant. Hier wird
    der Mindestbestellwert im Auge behalten, bei Bedarf auf einen anderen
    Lieferanten umgestellt und bestellt. „Bestellen“ lässt die Browser-Erweiterung
    die Teile im Portal in den Warenkorb legen und legt die Lieferantenbestellung
    an; abgeschickt wird beim Lieferanten nichts.
-->
<template>
    <div class="ps-basket">
        <v-alert v-if="error" type="warning" variant="tonal" density="compact" closable @click:close="error = ''">{{ error }}</v-alert>

        <v-alert
            v-for="n in shownNotices" :key="n.key"
            :type="n.type" variant="tonal" density="compact" closable
            @click:close="closeNotice(n)"
        >
            <div>{{ n.text }}</div>
            <div v-if="n.order_id" class="ps-basket__notice-link">
                <router-link :to="entityRoute('purchase_order', n.order_id)">{{ n.ordnumber || n.order_id }}</router-link>
            </div>
            <div v-for="q in n.qtyNotes || []" :key="q.key">{{ t('PartSearch.basket.qtyNote', q) }}</div>
            <div v-if="n.after">{{ n.after }}</div>
            <div v-if="n.warning" class="ps-basket__notice-warning">{{ n.warning }}</div>
            <a v-if="n.url" :href="n.url" target="_blank" rel="noopener noreferrer">{{ t('PartSearch.basket.openPortal') }}</a>
        </v-alert>

        <!-- Auch beim erneuten Laden: ein alter Stand soll nicht für den aktuellen gehalten werden -->
        <v-progress-linear v-if="basketLoading" indeterminate color="primary" rounded role="progressbar" :aria-label="t('PartSearch.basket.loading')" />

        <v-alert v-if="loadError" type="warning" variant="tonal" density="compact">
            {{ t('PartSearch.basket.loadError') }} {{ loadError }}
            <template #append>
                <v-btn size="small" variant="tonal" prepend-icon="mdi-refresh" :disabled="basketLoading" :title="t('PartSearch.basket.reload')" :aria-label="t('PartSearch.basket.reload')" @click="load">
                    {{ t('PartSearch.basket.reload') }}
                </v-btn>
            </template>
        </v-alert>

        <template v-else-if="basket">
            <div v-if="!basket.suppliers.length" class="ps-basket__empty">
                <v-icon size="x-large">mdi-cart-outline</v-icon>
                <strong>{{ t('PartSearch.basket.empty') }}</strong>
                <span>{{ t('PartSearch.basket.emptyHint') }}</span>
            </div>

            <section-card
                v-for="s in basket.suppliers" :key="s.key"
                :title="s.name" icon="mdi-cart-outline"
            >
                <template #actions>
                    <v-btn
                        v-if="safeUrl(s.url)" size="small" variant="text" prepend-icon="mdi-open-in-new"
                        :href="safeUrl(s.url)" target="_blank" rel="noopener noreferrer"
                        :title="t('PartSearch.basket.openPortal')" :aria-label="t('PartSearch.basket.openPortal')"
                    >{{ t('PartSearch.basket.openPortal') }}</v-btn>
                    <v-btn
                        v-if="canOrder" size="small" color="primary" variant="flat" prepend-icon="mdi-cart-check"
                        :loading="busy === s.key" :disabled="locked"
                        :title="orderLabel(s)" :aria-label="orderLabel(s)"
                        @click="order(s)"
                    >{{ orderLabel(s) }}</v-btn>
                    <span v-else class="ps-basket__muted">{{ t('PartSearch.basket.noPermission') }}</span>
                </template>

                <!-- Mindestbestellwert -->
                <div v-if="s.min_order" class="ps-basket__min" :class="{ 'ps-basket__min--ok': !(s.missing > 0) }">
                    <v-progress-linear
                        :model-value="Math.min(100, (Number(s.total) / Number(s.min_order)) * 100)"
                        :color="s.missing > 0 ? 'warning' : 'success'" height="0.5rem" rounded
                    />
                    <span>{{ minText(s) }}</span>
                    <span v-if="noPriceCount(s)" class="ps-basket__muted">{{ t('PartSearch.basket.noPriceNote', { count: noPriceCount(s) }, noPriceCount(s)) }}</span>
                </div>
                <div v-if="s.missing > 0" class="ps-basket__below">
                    <span>{{ t(hasAlternative(s) ? 'PartSearch.basket.belowMin' : 'PartSearch.basket.belowMinNoAlt', { min: money(s.min_order), missing: money(s.missing) }) }}</span>
                    <v-btn
                        v-if="!moveAllLines(s).length && suggestedLines(s).length" size="small" color="warning" variant="flat" prepend-icon="mdi-swap-horizontal"
                        :loading="busy === 'move:' + s.key" :disabled="locked"
                        :title="t('PartSearch.basket.moveAll')" :aria-label="t('PartSearch.basket.moveAll')"
                        @click="moveSuggestedLines(s)"
                    >{{ t('PartSearch.basket.moveAll') }}</v-btn>
                </div>
                <!-- Ein Vorschlag für den ganzen Korb: die Teile, die zusammen bei einem anderen Lieferanten bestellt werden können -->
                <div v-if="moveAllLines(s).length" class="ps-basket__suggest">
                    <div class="ps-basket__suggest-text">
                        <strong>{{ moveAllTitle(s) }}</strong>
                        <span v-if="moveAllPrice(s)">{{ moveAllPrice(s) }}</span>
                        <span v-if="moveAllInfo(s).collect" class="ps-basket__collect">{{ t('PartSearch.basket.moveAllCollect', { missing: money(s.missing) }) }}</span>
                        <span>{{ moveAllStand(s) }}</span>
                    </div>
                    <v-btn
                        size="small" :color="moveAllInfo(s).collect ? undefined : 'warning'" :variant="moveAllInfo(s).collect ? 'tonal' : 'flat'" prepend-icon="mdi-swap-horizontal"
                        :loading="busy === 'move:' + s.key" :disabled="locked"
                        :title="moveAllButton(s)" :aria-label="moveAllButton(s)"
                        @click="moveSuggestedLines(s)"
                    >{{ moveAllButton(s) }}</v-btn>
                </div>
                <div v-if="s.short > 0" class="ps-basket__short">
                    <v-icon size="small">mdi-package-variant-closed-remove</v-icon>
                    {{ t('PartSearch.basket.shortCount', { count: s.short }, s.short) }}
                </div>

                <!-- Fortschritt im Portal -->
                <div v-if="run?.key === s.key" class="ps-basket__run" role="status">
                    <v-progress-linear indeterminate color="primary" rounded />
                    <span>{{ run.cancelling ? t('PartSearch.basket.run.cancelling') : t('PartSearch.basket.run.running', { name: s.name }) }}</span>
                    <v-btn size="small" variant="tonal" :disabled="run.cancelling" :title="t('PartSearch.basket.run.cancel')" :aria-label="t('PartSearch.basket.run.cancel')" @click="cancelRun">{{ t('PartSearch.basket.run.cancel') }}</v-btn>
                </div>

                <div class="ps-basket__table-wrap">
                    <table class="ps-basket__table">
                        <thead>
                            <tr>
                                <th>{{ t('PartSearch.basket.col.part') }}</th>
                                <th>{{ t('PartSearch.basket.col.order') }}</th>
                                <th>{{ t('PartSearch.basket.col.qty') }}</th>
                                <th class="ps-basket__num">{{ t('PartSearch.basket.col.price') }}</th>
                                <th class="ps-basket__num">{{ t('PartSearch.basket.col.total') }}</th>
                                <th>{{ t('PartSearch.basket.col.needed') }}</th>
                                <th>{{ t('PartSearch.basket.col.arrival') }}</th>
                                <th />
                            </tr>
                        </thead>
                        <tbody>
                            <template v-for="line in s.lines" :key="line.id">
                                <tr>
                                    <td>
                                        <strong>{{ line.number }}</strong>
                                        <div class="ps-basket__muted">{{ [line.brand, line.description].filter(Boolean).join(' ') }}</div>
                                        <a v-if="!s.vendor_id && safeUrl(line.url)" class="ps-basket__link" :href="safeUrl(line.url)" target="_blank" rel="noopener noreferrer">
                                            {{ t('PartSearch.basket.link') }}
                                        </a>
                                    </td>
                                    <td>
                                        <router-link v-if="line.oe_id && entityRoute('order', line.oe_id)" :to="entityRoute('order', line.oe_id)">
                                            {{ line.ordnumber || line.oe_id }}
                                        </router-link>
                                        <div v-if="line.customer" class="ps-basket__muted">{{ line.customer }}</div>
                                        <div v-if="line.plate" class="ps-basket__muted">{{ line.plate }}</div>
                                    </td>
                                    <td class="ps-basket__qty">
                                        <!-- Hinweis am umgebenden Element: ein gesperrtes Feld zeigt selbst keinen -->
                                        <div :title="line.orderitem_id ? t('PartSearch.basket.qtyLocked') : undefined">
                                            <v-text-field
                                                :key="fieldKey(line, 'qty')"
                                                type="number" min="1" step="1" :model-value="line.qty" :disabled="!!line.orderitem_id || locked"
                                                :aria-label="t('PartSearch.basket.col.qty')"
                                                @change="e => changeLine(line, { qty: Number(e.target.value) }, 'qty')"
                                            />
                                        </div>
                                    </td>
                                    <td class="ps-basket__num">
                                        <span v-if="hasPrice(line)">{{ money(line.price) }}</span>
                                        <span v-else class="ps-basket__muted">{{ t('PartSearch.basket.priceUnknown') }}</span>
                                    </td>
                                    <td class="ps-basket__num">{{ hasPrice(line) ? money(line.total) : '–' }}</td>
                                    <td class="ps-basket__needed">
                                        <v-text-field
                                            :key="fieldKey(line, 'needed_date')"
                                            type="date" :model-value="line.needed_date || ''" :min="calendar?.today" :disabled="locked"
                                            :aria-label="t('PartSearch.basket.col.needed')"
                                            @change="e => changeLine(line, { needed_date: e.target.value || null }, 'needed_date')"
                                        />
                                    </td>
                                    <td class="ps-basket__arrival-cell">
                                        <!-- Die Menge ist beim Lieferanten nicht gedeckt: statt eines Tags die lieferbare Menge -->
                                        <span v-if="line.short" class="ps-basket__late">{{ shortText(line) }}</span>
                                        <template v-else>
                                            <span v-if="line.late" class="ps-basket__late">{{ t('PartSearch.basket.late') }}</span>
                                            <span class="ps-basket__arrival" :class="{ 'ps-basket__late': line.late }">
                                                {{ line.arrival ? dayLabel(line.arrival, t, locale) : t('PartSearch.basket.arrivalUnknown') }}
                                            </span>
                                            <div v-if="line.urgent && !line.late" class="ps-basket__urgent">{{ t('PartSearch.basket.urgent') }}</div>
                                        </template>
                                    </td>
                                    <td class="ps-basket__actions">
                                        <v-btn
                                            icon="mdi-delete-outline" size="small" variant="text" :disabled="locked"
                                            :aria-label="t('PartSearch.basket.remove')" :title="t('PartSearch.basket.remove')"
                                            @click="removeLine(line)"
                                        />
                                    </td>
                                </tr>
                                <tr v-if="states[line.id] || suggested(line) || line.alternatives?.length">
                                    <td colspan="8" class="ps-basket__sub">
                                        <span v-if="states[line.id]" class="ps-basket__state" :class="'ps-basket__state--' + stateKind(line.id)">
                                            <v-icon size="small">{{ stateIcon(line.id) }}</v-icon>
                                            {{ stateText(line) }}
                                        </span>
                                        <span v-if="states[line.id]?.qty && Number(states[line.id].qty) !== wantedQty(line)" class="ps-basket__late">
                                            {{ t('PartSearch.basket.qtyDiffers', { qty: states[line.id].qty }) }}
                                        </span>
                                        <v-btn
                                            v-if="canOrder && states[line.id] && stateKind(line.id) === 'problem'"
                                            size="x-small" variant="tonal" :disabled="locked"
                                            :title="t('PartSearch.basket.takeAnyway')" :aria-label="t('PartSearch.basket.takeAnyway')" @click="takeAnyway(s, line)"
                                        >{{ t('PartSearch.basket.takeAnyway') }}</v-btn>
                                        <!-- Liegt vielleicht schon im Warenkorb: der Vermerk geht weg, das nächste Bestellen prüft den Warenkorb des Portals -->
                                        <v-btn
                                            v-if="canOrder && ['in_cart', 'unconfirmed'].includes(states[line.id]?.status)"
                                            size="x-small" variant="tonal" :disabled="locked"
                                            :title="t('PartSearch.basket.retry')" :aria-label="t('PartSearch.basket.retry')" @click="retryLine(line)"
                                        >{{ t('PartSearch.basket.retry') }}</v-btn>

                                        <v-btn
                                            v-if="suggested(line)"
                                            size="small" color="warning" variant="flat" :disabled="locked"
                                            :title="moveToText(line, suggested(line))" :aria-label="moveToText(line, suggested(line))"
                                            @click="moveLine(s, line, line.suggest)"
                                        >{{ moveToText(line, suggested(line)) }}</v-btn>
                                        <v-menu v-if="otherAlternatives(line).length">
                                            <template #activator="{ props: menu }">
                                                <v-btn
                                                    v-bind="menu" size="small" variant="text" prepend-icon="mdi-swap-horizontal" :disabled="locked"
                                                    :title="t('PartSearch.basket.moveMenu')" :aria-label="t('PartSearch.basket.moveMenu')"
                                                >
                                                    {{ t('PartSearch.basket.moveMenu') }}
                                                </v-btn>
                                            </template>
                                            <v-list density="compact">
                                                <v-list-item
                                                    v-for="alt in otherAlternatives(line)" :key="alt.index"
                                                    :title="t('PartSearch.basket.moveItem', { supplier: alt.supplier })"
                                                    :subtitle="altInfo(line, alt)"
                                                    :disabled="locked"
                                                    @click="moveLine(s, line, alt.index)"
                                                />
                                            </v-list>
                                        </v-menu>
                                    </td>
                                </tr>
                            </template>
                        </tbody>
                    </table>
                </div>

                <div v-if="canOrder && s.vendor_id && safeUrl(s.url) && (!extension.cart || extensionOld)" class="ps-basket__hint" :class="{ 'ps-basket__hint--old': extensionOld }">
                    <v-icon size="small">mdi-puzzle-outline</v-icon>
                    <div>
                        {{ t(extensionOld ? 'PartSearch.basket.extensionOldHint' : 'PartSearch.basket.extensionHint') }}
                        <part-search-extension-steps v-if="extensionOld" class="ps-basket__steps" />
                    </div>
                </div>
            </section-card>

            <!-- Zuletzt bestellt -->
            <section-card v-if="basket.ordered?.length" :title="t('PartSearch.basket.last.title')" icon="mdi-history">
                <ul class="ps-basket__ordered">
                    <li v-for="o in basket.ordered" :key="o.key">
                        <div class="ps-basket__ordered-head">
                            <strong>{{ o.name }}</strong>
                            <span class="ps-basket__muted">{{ new Date(o.ordered_at).toLocaleString(locale) }}</span>
                            <router-link v-if="o.order_oe_id" :to="entityRoute('purchase_order', o.order_oe_id)">{{ o.ordnumber || o.order_oe_id }}</router-link>
                            <span>{{ money(o.total) }} €</span>
                            <span v-if="o.arrival" class="ps-basket__muted">{{ t('PartSearch.basket.last.arrival') }}: {{ dayLabel(o.arrival, t, locale) }}</span>
                            <v-spacer />
                            <v-btn
                                v-if="canOrder" size="small" variant="tonal" prepend-icon="mdi-undo"
                                :disabled="locked || !!o.closed"
                                :title="t('PartSearch.basket.last.revert')" :aria-label="t('PartSearch.basket.last.revert')"
                                @click="revert(o)"
                            >{{ t('PartSearch.basket.last.revert') }}</v-btn>
                        </div>
                        <div class="ps-basket__muted">
                            {{ o.lines.map(l => `${l.qty} × ${l.number}`).join(', ') }}
                        </div>
                        <div v-if="o.closed" class="ps-basket__muted">{{ t('PartSearch.basket.last.closed') }}</div>
                    </li>
                </ul>
            </section-card>
        </template>
    </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { entityRoute } from '@/core/constants/routes.js'
import { formatNumber } from '@/core/utils/numberFormat.js'
import * as alerts from '@/core/utils/alerts.js'
import * as toasts from '@/core/utils/toasts.js'
import { extension, extensionOutdated, watchExtension, partSearchErrorText, PartSearchBrowserError, PartSearchSessionChanged } from '../composables/usePartSearch.js'
import PartSearchExtensionSteps from './part-search-extension.steps.vue'
import {
    basket, basketLoading, calendar, loadBasket, updateBasketLine, removeBasketLine, moveBasketLine, moveBasketSuggested,
    orderBasket, revertBasketOrder, dayLabel, fillCartInBrowser, normalizeNumber, safeUrl,
    IN_PORTAL, portalStates as states, portalHints, portalActive, orderActive, partSearchEpoch, bindPartSearchSession, roundCent, roundFine,
    setPortalState, dropPortalStates, closePortalHint, reconcilePortalStates,
} from '../composables/usePartSearchBasket.js'

const { t, locale } = useI18n()
const oserp = oserpStore()
bindPartSearchSession(oserp.session)
const canOrder = computed(() => oserp.checkPermission('purchase_order_edit'))

const error = ref('')
const loadError = ref('')
const busy = ref('')            // Schlüssel des Lieferanten (oder 'move:…'), solange etwas läuft
// Solange etwas läuft, auch ein Lauf im Portal aus einem anderen (inzwischen geschlossenen) Fenster, ist alles gesperrt, was den Korb ändert
// (orderActive: ein Bestellvorgang, auch während einer Rückfrage)
const locked = computed(() => !!busy.value || portalActive.value || orderActive.value)
const notices = ref([])         // Ergebnismeldungen; bleiben stehen, auch wenn der Lieferant aus dem Korb ist
/** Entschärft Text für einen Titel, den SweetAlert2 als HTML auswertet (der Text der Rückfrage und die Einblendungen sind Text) */
const htmlText = value => String(value ?? '').replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[ch])

// Wer busy gesetzt hat, löscht es auch wieder: ein Vorgang, der nach einem Wechsel von Benutzer oder Firma endet,
// darf die Anzeige eines inzwischen gestarteten neuen Vorgangs nicht löschen
let busyOwner = null
function claimBusy(key) {
    const mine = {}
    busyOwner = mine
    busy.value = key
    return mine
}
/** Löscht busy, wenn es noch dem Aufrufer gehört; liefert, ob es ihm gehörte */
function releaseBusy(mine) {
    if (busyOwner !== mine) return false
    busyOwner = null
    busy.value = ''
    return true
}
const run = ref(null)           // laufender Warenkorb-Auftrag im Portal: {key, name, cancelling}
// Die Vermerke je Zeile (id) aus dem letzten Lauf im Portal leben im Modul (usePartSearchBasket.js): sie überstehen das Schließen
// des Dialogs und den Wechsel zwischen Auftrag und Seite
const resets = ref({})          // Zähler je Eingabefeld: ein Feld mit abgelehntem Wert wird neu aufgebaut und zeigt wieder den gespeicherten
let currentJob = null
let noticeCounter = 0

// Benutzer oder Firma wechseln: ein laufender Lauf im Portal wird abgebrochen, Meldungen der alten Sitzung verschwinden
watch(partSearchEpoch, () => {
    cancelRun()
    notices.value = []
    error.value = ''
    loadError.value = ''
    resets.value = {}
})

/** Text eines Fehlers für den Benutzer (Meldungen des Servers wörtlich, Netzfehler übersetzt) */
const errorText = e => partSearchErrorText(e, t, t('PartSearch.basket.error.other'))
const money = value => formatNumber(value, locale.value)
const arrivalText = day => (day ? dayLabel(day, t, locale.value) : t('PartSearch.basket.arrivalUnknown'))
const priceText = price => (price === null || price === undefined || !Number.isFinite(Number(price)) ? t('PartSearch.basket.priceUnknown') : `${money(price)} €`)
/** Die Erweiterung meldet sich und kann einlegen, ist aber älter als gefordert: sie drückt Knöpfe weniger streng und wird nicht benutzt */
const extensionOld = computed(() => extension.ready && extension.cart && extensionOutdated())
const orderLabel = s => t(s.vendor_id ? 'PartSearch.basket.order' : 'PartSearch.basket.orderShop')

// Meldungen: Ergebnisse dieses Fensters und die bleibenden Hinweise aus dem Modul (Teil liegt noch im Warenkorb des Portals)
const shownNotices = computed(() => [
    ...portalHints.value.map(hint => ({
        key: `hint${hint.key}`, hint: hint.key, type: 'warning', url: hint.url,
        text: t(hint.kind === 'qty' ? 'PartSearch.basket.leftInCartQty' : 'PartSearch.basket.leftInCart', { number: hint.number, qty: hint.qty, name: hint.name }),
    })),
    ...notices.value,
])
const closeNotice = n => { if (n.hint) closePortalHint(n.hint); else notices.value = notices.value.filter(x => x !== n) }

function minText(s) {
    const params = { total: money(s.total), min: money(s.min_order), missing: money(s.missing) }
    return t(s.missing > 0 ? 'PartSearch.basket.minMissing' : 'PartSearch.basket.minReached', params)
}

/** Lädt den Bestellkorb; ein Ladefehler bleibt bis zum nächsten erfolgreichen Laden stehen */
async function load() {
    const epoch = partSearchEpoch.value
    loadError.value = ''
    try {
        await loadBasket()
    } catch (e) {
        if (partSearchEpoch.value === epoch) loadError.value = errorText(e)
    }
}
// Kommt der Korb anderswo (Suchkarte) an, ist der alte Fehler überholt
watch(basket, value => { if (value) loadError.value = '' })

let mounted = true
onMounted(() => {
    watchExtension()
    return load()
})
onBeforeUnmount(() => {
    mounted = false
    // Mitten im Füllen des Warenkorbs: die Meldung muss das Schließen überleben, daher als Einblendung.
    // Die bis dahin erreichten Vermerke bleiben im Modul stehen.
    if (!run.value) return
    cancelRun()
    toasts.info(t('PartSearch.basket.cancelledNote', { name: run.value.name }))
})

// ── Ausweichen ──

const suggested = line => (line.suggest === null || line.suggest === undefined ? null : (line.alternatives || []).find(a => a.index === line.suggest) || null)
const otherAlternatives = line => (line.alternatives || []).filter(a => a.index !== line.suggest)
const suggestedLines = s => s.lines.filter(line => suggested(line))
const hasAlternative = s => s.lines.some(line => line.alternatives?.length)
/** Zeilen, die der Knopf im Kasten „ganzer Korb“ umstellt: ihr Vorschlag führt zum Lieferanten des Kastens */
const moveAllLines = s => (s.move_all ? s.lines.filter(line => suggested(line)?.source_id === s.move_all.source_id) : [])

/** Führt eine Aktion am Korb aus; Fehler erscheinen oben als Warnung. Läuft schon etwas, geschieht nichts (kein doppelter Klick). */
async function guarded(key, action) {
    // Der eigene Bestellvorgang hält die Sperre selbst (ownOrder) und darf seine Schritte ausführen
    if (locked.value && !ownOrder) return undefined
    const epoch = partSearchEpoch.value
    const mine = claimBusy(key)
    error.value = ''
    try {
        return await action()
    } catch (e) {
        // Hat die Sitzung inzwischen gewechselt, gehört der Fehler zur alten Firma
        if (partSearchEpoch.value === epoch) error.value = errorText(e)
        return undefined
    } finally {
        releaseBusy(mine)
    }
}

/** Zeile umstellen; die Datenbank tut nichts, wenn die Zeile nicht mehr so vorliegt (dann ist der neue Stand schon geladen) */
async function moveLine(s, line, index) {
    const result = await guarded('move', () => moveBasketLine(line.id, index, { source_id: s.source_id ?? null, number: line.number }))
    if (result && result.moved === false) toasts.info(t('PartSearch.basket.changed'))
}

/**
 * Zeilen mit Vorschlag auf einmal umstellen: ein Aufruf, die Datenbank stellt in einer Transaktion um. Gibt es den Kasten
 * „ganzer Korb“, gehen nur dessen Zeilen und nur zu dessen Lieferanten.
 */
async function moveSuggestedLines(s) {
    const all = moveAllLines(s)
    const lines = all.length ? all : suggestedLines(s)
    const guard = { from_source_id: s.source_id ?? null }
    if (all.length) guard.to_source_id = s.move_all.source_id
    const result = await guarded('move:' + s.key, () => moveBasketSuggested(lines.map(line => line.id), guard))
    if (!result) return
    const moved = result.moved ?? 0
    if (moved === 0) toasts.info(t('PartSearch.basket.changed'))
    else toasts.success(t('PartSearch.basket.moved', { count: moved }, moved))
}

const round = roundCent
const hasPrice = line => line.price !== null && line.price !== undefined
const noPriceCount = s => s.lines.filter(line => !hasPrice(line)).length

/**
 * Preisunterschied einer Alternative für die ganze Zeile (positiv: dort teurer); null ohne bekannten Preis oder bei gleichem Preis.
 * Gerechnet wird mit den feinen Einzelpreisen (fünf Stellen, wie gespeichert); ein Unterschied unter einem Cent gilt als gleich.
 */
function priceDiff(line, alt) {
    if (!hasPrice(line) || alt.price === null || alt.price === undefined) return null
    const raw = roundFine((Number(alt.price) - Number(line.price)) * Number(line.qty))
    if (Math.abs(raw) < 0.01) return null
    // Angezeigt wird der Unterschied der Zeilensummen, wie die Datenbank sie rechnet (je Zeile auf Cent)
    const diff = roundCent(roundCent(Number(alt.price) * Number(line.qty)) - roundCent(Number(line.price) * Number(line.qty)))
    return diff === 0 ? null : diff
}
function diffText(line, alt) {
    const diff = priceDiff(line, alt)
    if (diff === null) return ''
    return t(diff > 0 ? 'PartSearch.basket.diffMore' : 'PartSearch.basket.diffLess', { diff: money(Math.abs(diff)) })
}
const moveToText = (line, alt) => [t('PartSearch.basket.moveTo', { supplier: alt.supplier, price: priceText(alt.price), arrival: arrivalText(alt.arrival) }), diffText(line, alt)].filter(Boolean).join(' · ')

/** Untertitel eines Eintrags im Menü „Anderswo bestellen“: ein Text aus Teilen mit Trennpunkt */
function altInfo(line, alt) {
    let onTime = ''
    if (alt.on_time === true) onTime = t('PartSearch.basket.moveOnTime')
    else if (alt.on_time === false) onTime = t(alt.arrival ? 'PartSearch.basket.moveLate' : 'PartSearch.basket.moveArrivalUnknown')
    return [
        t(alt.arrival ? 'PartSearch.basket.moveInfo' : 'PartSearch.basket.moveInfoNoArrival', { price: priceText(alt.price), arrival: arrivalText(alt.arrival) }),
        diffText(line, alt),
        alt.in_stock === false ? t('PartSearch.basket.moveNoStock') : '',
        onTime,
        alt.min_order ? t(alt.reaches ? 'PartSearch.basket.moveReaches' : 'PartSearch.basket.moveNotReaches') : '',
    ].filter(Boolean).join(' · ')
}

// Vorschlag für den ganzen Korb
/** Zahlen zum Kasten: Zeilen, Preisvergleich (nur, wenn jede beteiligte Zeile und Alternative einen Preis hat), und ob Weitersammeln günstiger ist */
function moveAllInfo(s) {
    const lines = moveAllLines(s)
    const comparable = lines.length > 0 && s.move_all.total !== null && s.move_all.total !== undefined
        && lines.every(line => hasPrice(line) && suggested(line).price !== null && suggested(line).price !== undefined)
    const here = comparable ? round(lines.reduce((sum, line) => sum + (Number(line.total) || 0), 0)) : null
    // Unter einem Cent Unterschied (feine Einzelpreise) gelten beide Körbe als gleich teuer
    const raw = comparable ? roundFine(lines.reduce((sum, line) => sum + (Number(suggested(line).price) - Number(line.price)) * Number(line.qty), 0)) : 0
    const diff = comparable ? (Math.abs(raw) < 0.01 ? 0 : round((Number(s.move_all.total) || 0) - here)) : null
    // Das Umstellen kostet mehr, als hier bis zum Mindestbestellwert fehlt: weiter sammeln ist günstiger
    const collect = comparable && s.missing > 0 && diff - Number(s.missing) > 0.005
    return { lines, count: lines.length, comparable, here, diff, collect }
}
const moveAllTitle = s => {
    const { count } = moveAllInfo(s)
    return count < s.move_all.of
        ? t('PartSearch.basket.moveAllSome', { count, of: s.move_all.of, supplier: s.move_all.supplier })
        : t('PartSearch.basket.moveAllTitle', { count, supplier: s.move_all.supplier }, count)
}
const moveAllButton = s => {
    const { count } = moveAllInfo(s)
    return count < s.move_all.of
        ? t('PartSearch.basket.moveAllCountButton', { count, supplier: s.move_all.supplier }, count)
        : t('PartSearch.basket.moveAllButton', { supplier: s.move_all.supplier })
}
function moveAllPrice(s) {
    const { comparable, here, diff } = moveAllInfo(s)
    if (!comparable) return ''
    const same = Math.abs(diff) < 0.005
    const key = same ? 'moveAllPriceSame' : diff > 0 ? 'moveAllPriceMore' : 'moveAllPriceLess'
    // Gleich teuer heißt auch: dieselbe Zahl, nicht ein Cent Abstand durch das Runden
    return t(`PartSearch.basket.${key}`, { there: money(same ? here : s.move_all.total), here: money(here), diff: money(Math.abs(diff)) })
}
function moveAllStand(s) {
    const m = s.move_all
    const reached = Number(m.min_order) > 0 && Number(m.basket_total) >= Number(m.min_order)
    return t(reached ? 'PartSearch.basket.moveAllReaches' : 'PartSearch.basket.moveAllStand', { total: money(m.basket_total), min: money(m.min_order) })
}

const shortText = line => (line.stock === null || line.stock === undefined ? t('PartSearch.basket.shortUnknown') : t('PartSearch.basket.shortOnly', { count: formatNumber(line.stock, locale.value, Number.isInteger(Number(line.stock)) ? 0 : 2) }))

// ── Zeilen ──

const fieldKey = (line, field) => `${line.id}:${field}:${resets.value[`${line.id}:${field}`] || 0}`
const resetField = (line, field) => { resets.value[`${line.id}:${field}`] = (resets.value[`${line.id}:${field}`] || 0) + 1 }

async function changeLine(line, changes, field) {
    // Die Menge nimmt nur ganze Zahlen ab 1; anderes wird nicht gespeichert, das Feld zeigt wieder den gespeicherten Wert
    if (changes.qty !== undefined && !(Number.isInteger(changes.qty) && changes.qty >= 1)) {
        resetField(line, field)
        return
    }
    const done = await guarded('line', () => updateBasketLine(line.id, changes))
    // Bei Fehlern zeigt das Feld wieder den gespeicherten Wert; ein gesetzter Wert allein genügt dafür nicht,
    // denn das Feld hält seine Eingabe selbst
    if (done === undefined) resetField(line, field)
}

// Der Vermerk aus dem Lauf im Portal geht mit dem Korb weg; lag die Zeile im Warenkorb des Portals, steht ein Hinweis dazu da
const removeLine = line => guarded('line', () => removeBasketLine(line.id))

// ── Bestellen ──

function notify(type, text, extra = {}) {
    notices.value = [{ key: ++noticeCounter, type, text, ...extra, url: safeUrl(extra.url) }, ...notices.value]
}

const confirmed = answer => !!answer?.isConfirmed || answer === true

/** Legt die Lieferantenbestellung an und meldet das Ergebnis */
async function placeOrder(s, ids, { cart, warning = '' }) {
    // Menge, die das Portal abweichend in den Warenkorb legte, vor dem Löschen des Vermerks merken (je Gruppe einmal)
    const qtyNotes = [...new Map(s.lines
        .filter(line => ids.includes(line.id) && states[line.id]?.qty && Number(states[line.id].qty) !== wantedQty(line))
        .map(line => {
            const key = `${normalizeNumber(line.number)}|${normalizeNumber(line.brand)}`
            return [key, { key, number: line.number, wanted: wantedQty(line), qty: states[line.id].qty }]
        })).values()]
    const result = await orderBasket(ids)
    if (!s.vendor_id) {
        notify('success', t('PartSearch.basket.orderedShop', { name: s.name }))
    } else if (cart) {
        notify(warning ? 'warning' : 'success', t('PartSearch.basket.ordered', { name: s.name }), {
            order_id: result.id, ordnumber: result.ordnumber, qtyNotes, warning, after: t('PartSearch.basket.cartOpen', { name: s.name }),
        })
    } else {
        notify('success', t('PartSearch.basket.ordered', { name: s.name }), {
            order_id: result.id, ordnumber: result.ordnumber, after: t('PartSearch.basket.cartSelf', { name: s.name }), url: s.url,
        })
    }
    dropPortalStates(ids)
    return result
}

/** Zeilen, Nummern und Mengen eines Blocks als ein Text, zum Vergleichen */
const blockSignature = s => `${s.source_id ?? ''}|${s.lines.map(line => `${line.id}:${normalizeNumber(line.number)}:${Number(line.qty)}`).sort().join(',')}`

/**
 * Lädt den Korb neu und liefert den frischen Block des Lieferanten — null, wenn er nicht mehr dem angezeigten entspricht
 * (Zeilen, Nummern, Mengen): dann ist inzwischen etwas anderswo geändert worden, und es wird nichts bestellt.
 */
async function freshBlock(s) {
    const before = blockSignature(s)
    await loadBasket()
    const fresh = basket.value?.suppliers?.find(x => x.key === s.key)
    return fresh && blockSignature(fresh) === before ? fresh : null
}

/** Was vor dem Bestellen auffällt, als Zeilen für die eine Rückfrage */
function orderConcerns(s) {
    const concerns = []
    if (s.missing > 0) concerns.push(t('PartSearch.basket.askMin', { min: money(s.min_order), missing: money(s.missing) }))
    const count = test => s.lines.filter(test).length
    const short = count(line => line.short)
    if (short) concerns.push(t('PartSearch.basket.askShort', { count: short }, short))
    const late = count(line => line.late && !line.short)
    if (late) concerns.push(t('PartSearch.basket.askLate', { count: late }, late))
    const noPrice = noPriceCount(s)
    if (noPrice) concerns.push(t('PartSearch.basket.askNoPrice', { count: noPrice }, noPrice))
    return concerns
}

// Dieses Fenster führt gerade einen Bestellvorgang aus (die Sperre orderActive gilt in allen Fenstern).
// Der Merker ist die Marke des Vorgangs: ein alter Vorgang, der nach einem Sitzungswechsel endet, löscht die Marke eines neuen nicht.
let ownOrder = null

/**
 * Bestellen: vom Klick bis zum Ende (Rückfragen, Lauf im Portal, Bestellung, auch bei Abbruch und Fehler) läuft in allen
 * Ansichten höchstens ein Vorgang; die Sperre wird sofort und synchron gesetzt (Doppelklick) und immer wieder freigegeben.
 */
async function order(s) {
    if (locked.value) return
    const epoch = partSearchEpoch.value
    orderActive.value = true
    const mine = {}
    ownOrder = mine
    try {
        await runOrder(s)
    } finally {
        if (ownOrder === mine) ownOrder = null
        // Nach einem Wechsel von Benutzer oder Firma hat das Zurücksetzen die Sperre schon gelöst (und ein neuer Vorgang kann laufen)
        if (epoch === partSearchEpoch.value) orderActive.value = false
    }
}

async function runOrder(s) {
    const epoch = partSearchEpoch.value
    // Der angezeigte Stand kann veraltet sein (anderes Fenster, anderer Benutzer): erst neu laden und vergleichen,
    // bevor irgendetwas im Portal geschieht
    const mine = claimBusy(s.key)
    error.value = ''
    let fresh = null
    try {
        fresh = await freshBlock(s)
    } catch (e) {
        if (partSearchEpoch.value === epoch) error.value = errorText(e)
        return
    } finally {
        releaseBusy(mine)
    }
    // Nach jedem Warten gilt: hat die Sitzung gewechselt, endet der Vorgang still
    if (partSearchEpoch.value !== epoch) return
    if (!fresh) {
        error.value = t('PartSearch.basket.changedOrder')
        return
    }
    s = fresh

    // Eine Menge von 0 gäbe eine Bestellung, die die Datenbank ablehnt: im Portal wird dann gar nichts eingelegt
    const empty = s.lines.find(line => !(Number(line.qty) > 0))
    if (empty) {
        error.value = t('PartSearch.basket.qtyZero', { number: empty.number })
        return
    }

    // Das Einlegen im Portal braucht die Erweiterung in einer Fassung, die streng genug drückt
    const cartPossible = !!(s.vendor_id && safeUrl(s.url) && extension.ready && extension.cart && !extensionOutdated())
    const noCart = s.vendor_id && !cartPossible ? t(extensionOld.value ? 'PartSearch.basket.noExtensionOld' : 'PartSearch.basket.noExtensionAsk') : ''

    // Eine einzige Rückfrage, die alles Auffällige nennt (auch, dass ohne Erweiterung nur die Bestellung angelegt wird)
    const concerns = orderConcerns(s)
    let asked = false
    if (concerns.length) {
        const text = [...concerns, noCart].filter(Boolean).map(line => `• ${line}`).join('\n')
        const answer = await alerts.question(text, t('PartSearch.basket.askTitle', { name: htmlText(s.name) }), t('PartSearch.basket.orderAnyway'), t('PartSearch.basket.cancel'), true)
        if (!confirmed(answer) || partSearchEpoch.value !== epoch) return
        asked = true
    } else if (noCart) {
        const answer = await alerts.question(noCart, '', t('PartSearch.basket.noExtensionConfirm'), t('PartSearch.basket.cancel'))
        if (!confirmed(answer) || partSearchEpoch.value !== epoch) return
        asked = true
    }
    const ids = s.lines.map(line => line.id)

    // Shop ohne Lieferanten: nur vermerken
    if (!s.vendor_id) {
        await guarded(s.key, () => placeOrder(s, ids, { cart: false }))
        return
    }

    // Im Portal in den Warenkorb legen, wenn die Erweiterung das kann
    if (cartPossible) {
        const done = await fillInPortal(s)
        if (done !== 'fallback' || partSearchEpoch.value !== epoch) return
        // Die Erweiterung hat sich unterwegs verabschiedet. Wurde schon gefragt, gilt die Antwort nicht für „ohne Erweiterung“:
        // dann wird nichts bestellt.
        if (asked) {
            error.value = t('PartSearch.basket.extensionGone')
            return
        }
        const answer = await alerts.question(t('PartSearch.basket.noExtensionAsk'), '', t('PartSearch.basket.noExtensionConfirm'), t('PartSearch.basket.cancel'))
        if (!confirmed(answer) || partSearchEpoch.value !== epoch) return
    }

    // Ohne Erweiterung: nur die Bestellung anlegen (die Rückfrage dazu ist schon beantwortet)
    await guarded(s.key, () => placeOrder(s, ids, { cart: false }))
}

/** Bricht den Lauf im Portal ab; das Schlussergebnis der Erweiterung kommt noch (bis zu 16 Sekunden) */
function cancelRun() {
    if (!run.value || run.value.cancelling) return
    run.value.cancelling = true
    currentJob?.cancel()
}

/**
 * Lässt die Erweiterung den Warenkorb füllen und bestellt, was darin liegt
 *
 * Zeilen, die schon im Warenkorb liegen (added, in_cart, unconfirmed aus einem früheren Lauf), gehen nicht noch einmal
 * an die Erweiterung; added wird direkt bestellt. Zeilen mit gleicher Nummer und Marke gehen als eine Zeile mit der
 * Summe der Mengen. Was die Erweiterung meldet, bleibt je Zeile im Modul stehen — auch bei Abbruch, Zeitablauf und Fehlern.
 * Bestellt wird danach immer, was im Warenkorb liegt, nur beim Abbruch durch den Benutzer nicht (auch nicht, wenn die
 * Erweiterung noch „ok“ meldet).
 *
 * @returns {Promise<string>} 'fallback', wenn die Erweiterung nicht zur Verfügung steht
 */
async function fillInPortal(s) {
    const epoch = partSearchEpoch.value
    // Benutzer oder Firma haben inzwischen gewechselt: nichts mehr vermerken oder bestellen
    const stale = () => partSearchEpoch.value !== epoch
    const mine = claimBusy(s.key)
    portalActive.value = true
    error.value = ''
    try {
        const byId = new Map(s.lines.map(line => [line.id, line]))
        const groups = new Map()
        for (const line of s.lines.filter(line => !IN_PORTAL.includes(states[line.id]?.status))) {
            const number = normalizeNumber(line.number)
            const key = number ? `${number}|${normalizeNumber(line.brand)}` : `#${line.id}`
            const group = groups.get(key) || { id: line.id, number: line.number, brand: line.brand, qty: 0, ids: [] }
            group.qty += Number(line.qty)
            group.ids.push(line.id)
            groups.set(key, group)
        }
        const byRep = new Map([...groups.values()].map(group => [group.id, group]))
        const setGroup = (group, status, qty) => { if (!stale()) group.ids.forEach(id => setPortalState(s, byId.get(id), status, qty, group.qty)) }

        let result = null
        let failure = null
        let userCancelled = false
        if (groups.size) {
            groups.forEach(group => setGroup(group, 'waiting'))
            currentJob = fillCartInBrowser(
                { url: safeUrl(s.url), lines: [...groups.values()].map(group => ({ id: group.id, number: group.number, brand: group.brand, qty: group.qty })) },
                progress => { const group = byRep.get(progress.line); if (group) setGroup(group, progress.status) },
            )
            run.value = { key: s.key, name: s.name, cancelling: false }
            try {
                result = await currentJob.promise
            } catch (e) {
                failure = e
            }
            currentJob = null
            if (busyOwner === mine) {
                userCancelled = !!run.value?.cancelling
                run.value = null    // Füllen beendet; ab hier gibt es nichts mehr abzubrechen
            }
            if (stale()) return 'done'
            if (failure instanceof PartSearchBrowserError && ['extension_missing', 'extension_old'].includes(failure.status)) {
                groups.forEach(group => dropPortalStates(group.ids))
                return 'fallback'
            }
            for (const line of result?.lines || []) {
                const group = byRep.get(line.id)
                if (group) setGroup(group, String(line.status || ''), line.qty)
            }
            // Zeilen, zu denen die Erweiterung nichts meldete, gelten als nicht versucht; war eine gerade in Arbeit, ist offen,
            // ob sie schon im Warenkorb liegt
            for (const group of groups.values()) {
                const status = states[group.ids[0]]?.status
                if (status === 'waiting') setGroup(group, 'skipped')
                else if (status === 'working') setGroup(group, 'unconfirmed')
            }
            // Ist gar nichts versucht worden, bleibt der Korb ohne Vermerke
            if ([...groups.values()].every(group => states[group.ids[0]]?.status === 'skipped')) groups.forEach(group => dropPortalStates(group.ids))
        }

        const inPortal = status => s.lines.filter(line => states[line.id]?.status === status).length
        if (result?.status === 'cancelled' || userCancelled) {
            // Der Benutzer hat abgebrochen: nichts wird bestellt, die Vermerke bleiben stehen
            if (mounted) {
                const count = inPortal('added') + inPortal('in_cart')
                notify('info', count ? t('PartSearch.basket.cancelledCart', { name: s.name, count }, count) : t('PartSearch.basket.cancelledNone', { name: s.name }), { url: s.url })
            }
            return 'done'
        }
        if (result?.status === 'portal_login') notify('info', t('PartSearch.basket.login', { name: s.name }), { url: s.url })

        // Fehler der Erweiterung oder Zeitablauf: bestellt wird trotzdem, was nachweislich im Warenkorb liegt
        let problem = ''
        if (failure instanceof PartSearchBrowserError) problem = t(`PartSearch.basket.error.${['timeout', 'browser_error'].includes(failure.status) ? failure.status : 'other'}`)
        else if (failure) problem = errorText(failure)
        else if (['search_field_missing', 'browser_error'].includes(result?.status)) problem = t(`PartSearch.basket.error.${result.status}`)

        const addedLines = s.lines.filter(line => states[line.id]?.status === 'added')
        if (addedLines.length) {
            // Liegt nur ein Teil der Zeilen im Warenkorb und erreicht deren Summe den Mindestbestellwert nicht, steht das in der Meldung
            let warning = ''
            const total = round(addedLines.reduce((sum, line) => sum + (hasPrice(line) ? Number(line.total) || 0 : 0), 0))
            if (Number(s.min_order) > 0 && addedLines.length < s.lines.length && total < Number(s.min_order)) {
                warning = t('PartSearch.basket.cartPartial', { count: addedLines.length, of: s.lines.length, total: money(total), min: money(s.min_order) })
            }
            try {
                await placeOrder(s, addedLines.map(line => line.id), { cart: true, warning })
            } catch (e) {
                // Die Teile liegen schon im Warenkorb: der Vermerk bleibt, das nächste Bestellen bestellt sie in OSERP, ohne sie noch einmal einzulegen
                // Hat die Sitzung gewechselt, gehört der Vorgang zur alten Firma: keine Meldung
                if (e instanceof PartSearchSessionChanged || stale()) return 'done'
                problem = t('PartSearch.basket.cartFilledNoOrder', { name: s.name, message: errorText(e) })
            }
        } else if (!groups.size) {
            notify('info', t('PartSearch.basket.nothingToSend', { name: s.name }), { url: s.url })
        }
        if (problem) error.value = problem
        return 'done'
    } catch (e) {
        error.value = errorText(e)
        return 'done'
    } finally {
        currentJob = null
        // Anzeige nur löschen, wenn sie noch diesem Vorgang gehört
        if (releaseBusy(mine)) run.value = null
        if (!stale()) portalActive.value = false
        // Was inzwischen nicht mehr zur Zeile passt, verliert seinen Vermerk (mit Hinweis, wenn es im Warenkorb des Portals liegt)
        reconcilePortalStates()
    }
}

/** Zeile, die im Portal nicht klappte, trotzdem als bestellt übernehmen; liegt sie vielleicht im Warenkorb, steht die Meldung zum Warenkorb */
const takeAnyway = (s, line) => guarded(s.key, () => placeOrder(s, [line.id], { cart: IN_PORTAL.includes(states[line.id]?.status) }))

/** „Erneut versuchen“: der Vermerk geht weg, das nächste Bestellen gibt die Zeile wieder an die Erweiterung (die prüft zuerst den Warenkorb) */
const retryLine = line => dropPortalStates([line.id])

// ── Zustand einer Zeile nach dem Lauf im Portal ──

/** Gewünschte Menge der Zeile: bei zusammengefassten Zeilen die Summe der Gruppe */
const wantedQty = line => Number(states[line.id]?.wanted ?? line.qty)

function stateKind(id) {
    const status = states[id]?.status
    if (status === 'added') return 'ok'
    if (status === 'waiting') return 'wait'
    if (status === 'working') return 'work'
    return 'problem'
}
const stateIcon = id => ({ ok: 'mdi-check-circle', wait: 'mdi-clock-outline', work: 'mdi-progress-clock', problem: 'mdi-alert' })[stateKind(id)]
function stateText(line) {
    const kind = stateKind(line.id)
    if (kind === 'ok') return t('PartSearch.basket.run.added')
    if (kind === 'wait') return t('PartSearch.basket.run.waiting')
    if (kind === 'work') return t('PartSearch.basket.run.working')
    const status = states[line.id].status
    return t(`PartSearch.basket.why.${['not_found', 'no_cart_button', 'ambiguous', 'in_cart', 'unconfirmed', 'quantity', 'skipped'].includes(status) ? status : 'other'}`, { qty: wantedQty(line) })
}

// ── Zurücknehmen ──

async function revert(o) {
    const epoch = partSearchEpoch.value
    const answer = await alerts.question(t('PartSearch.basket.last.revertText'), t('PartSearch.basket.last.revertAsk', { name: htmlText(o.name) }), t('PartSearch.basket.last.revert'), t('PartSearch.basket.cancel'))
    if (!confirmed(answer) || partSearchEpoch.value !== epoch) return
    const result = await guarded('revert', () => revertBasketOrder(o.line_id))
    if (!result) return
    // Die Erfolgsmeldung der zurückgenommenen Bestellung ist überholt
    notices.value = notices.value.filter(n => !(n.order_id && String(n.order_id) === String(o.order_oe_id)))
    // dropped: Zeilen, die nicht zurück in den Korb kamen, weil dort für dieselbe Position schon eine neuere Auswahl liegt (ältere Datenbank: fehlt)
    const dropped = Math.max(0, Math.min(Number(result.lines) || 0, Math.floor(Number(result.dropped)) || 0))
    const back = Math.max(0, (Number(result.lines) || 0) - dropped)
    toasts.success([
        t('PartSearch.basket.last.reverted', { count: back }, back),
        dropped ? t('PartSearch.basket.last.revertedDropped', { count: dropped }, dropped) : '',
    ].filter(Boolean).join(' '))
}
</script>

<style scoped>
.ps-basket {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
}

.ps-basket__muted {
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
}

.ps-basket__empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xl);
    text-align: center;
    color: var(--oserp-text-muted);
}

.ps-basket__min {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
    margin-bottom: var(--oserp-gap);
}

.ps-basket__min--ok {
    color: rgb(var(--v-theme-success));
}

.ps-basket__below {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap);
    margin-bottom: var(--oserp-gap);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border-radius: var(--oserp-radius-sm);
    background: color-mix(in srgb, rgb(var(--v-theme-warning)) 14%, transparent);
}

.ps-basket__suggest {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: var(--oserp-gap);
    margin-bottom: var(--oserp-gap);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border-radius: var(--oserp-radius-sm);
    background: color-mix(in srgb, rgb(var(--v-theme-warning)) 14%, transparent);
}

.ps-basket__suggest-text {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
}

.ps-basket__short {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    margin-bottom: var(--oserp-gap);
    color: rgb(var(--v-theme-error));
    font-weight: var(--oserp-section-title-weight);
}

.ps-basket__run {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    margin-bottom: var(--oserp-gap);
    width: 100%;
}

.ps-basket__run .v-progress-linear {
    width: 100%;
}

.ps-basket__table-wrap {
    overflow-x: auto;
}

.ps-basket__table {
    width: 100%;
    border-collapse: collapse;
}

.ps-basket__table th {
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    text-align: left;
    font-size: 0.8125rem;
    font-weight: var(--oserp-section-title-weight);
    color: var(--oserp-text-muted);
    white-space: nowrap;
}

.ps-basket__table td {
    padding: var(--oserp-gap-sm);
    vertical-align: top;
    border-top: 1px solid var(--oserp-border-soft);
}

.ps-basket__table td.ps-basket__sub {
    display: table-cell;
    padding-top: 0;
    border-top: 0;
}

.ps-basket__sub > * + * {
    margin-left: var(--oserp-gap);
}

.ps-basket__table .ps-basket__num {
    text-align: right;
    white-space: nowrap;
}

.ps-basket__qty {
    min-width: 5.5rem;
    width: 6rem;
}

.ps-basket__needed {
    min-width: 11rem;
}

.ps-basket__arrival-cell {
    white-space: nowrap;
}

.ps-basket__arrival-cell > span + span {
    margin-inline-start: var(--oserp-gap-xs);
}

.ps-basket__actions {
    min-width: 3rem;
    white-space: nowrap;
}

.ps-basket__link {
    font-size: 0.875rem;
}

.ps-basket__arrival {
    font-weight: var(--oserp-section-title-weight);
}

.ps-basket__late {
    color: rgb(var(--v-theme-error));
    font-weight: var(--oserp-section-title-weight);
}

.ps-basket__urgent {
    color: rgb(var(--v-theme-warning));
    font-weight: var(--oserp-section-title-weight);
}

.ps-basket__state--ok {
    color: rgb(var(--v-theme-success));
}

.ps-basket__state--problem {
    color: rgb(var(--v-theme-warning));
}

.ps-basket__state--wait,
.ps-basket__state--work {
    color: var(--oserp-text-muted);
}

.ps-basket__hint {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap);
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
}

.ps-basket__hint--old {
    color: rgb(var(--v-theme-warning));
}

.ps-basket__steps {
    margin-top: var(--oserp-gap-sm);
}

.ps-basket__notice-link {
    font-weight: var(--oserp-section-title-weight);
}

.ps-basket__notice-warning,
.ps-basket__collect {
    font-weight: var(--oserp-section-title-weight);
}

.ps-basket__collect {
    color: rgb(var(--v-theme-warning));
}

.ps-basket__ordered {
    list-style: none;
    margin: 0;
    padding: 0;
}

.ps-basket__ordered li {
    padding: var(--oserp-gap-sm) 0;
}

.ps-basket__ordered li + li {
    border-top: 1px solid var(--oserp-border-soft);
}

.ps-basket__ordered-head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap);
}
</style>
