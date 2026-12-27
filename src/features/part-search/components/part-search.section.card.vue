<!-- src/features/part-search/components/part-search.section.card.vue -->
<!--
    Online-Teilesuche im Auftrag (LxCars, Schalter feature_part_search).

    Teilenummer eingeben → alle Lieferanten werden gleichzeitig gefragt, jede
    Antwort erscheint sofort. Ist nichts lieferbar, geht es von selbst weiter zu
    eBay und anderen Shops, zuletzt zu Claude. Eine Bezeichnung („Bremsscheibe
    vorne“) beantwortet Claude mit passenden Teilenummern zum Fahrzeug.

    Quellen, deren Portal den Server abweist, fragt die Browser-Erweiterung im
    Browser des Benutzers ab (im Ereignis mit „client“ gekennzeichnet): Die Karte
    gibt den Auftrag an die Erweiterung und lässt den Server die Antworten des
    Portals auswerten. Welche Stufe danach kommt, entscheidet dann die Karte.
-->
<template>
    <section-card :title="t('PartSearch.title')" icon="mdi-magnify-scan">
        <template v-if="canManage || basket" #actions>
            <v-btn
                v-if="basket" size="small" variant="tonal" prepend-icon="mdi-cart-outline" class="ps-basket-btn"
                :title="`${t('PartSearch.basketButton.label')} (${basket.count})`" :aria-label="`${t('PartSearch.basketButton.label')} (${basket.count})`" @click="basketOpen = true"
            >
                {{ t('PartSearch.basketButton.label') }}<v-chip size="x-small" class="ps-basket-count">{{ basket.count }}</v-chip>
            </v-btn>
            <v-btn v-if="canManage" size="small" variant="text" prepend-icon="mdi-store-cog-outline" :title="t('PartSearch.manage')" :aria-label="t('PartSearch.manage')" @click="sourcesOpen = true">{{ t('PartSearch.manage') }}</v-btn>
        </template>

        <form class="ps-search" @submit.prevent="search()">
            <v-text-field
                v-model="query"
                :label="t('PartSearch.input')"
                prepend-inner-icon="mdi-magnify"
                autocomplete="off"
                maxlength="80"
                clearable
                class="ps-search__input"
                @click:clear="reset"
            />
            <v-btn v-if="!running" type="submit" color="primary" variant="flat" :disabled="queryText().length < 3">{{ t('PartSearch.search') }}</v-btn>
            <v-btn v-else variant="tonal" prepend-icon="mdi-stop" :title="t('PartSearch.stop')" :aria-label="t('PartSearch.stop')" @click="stop">{{ t('PartSearch.stop') }}</v-btn>
        </form>

        <part-search-needed
            v-if="needed" :mode="neededMode" :days="neededDays" :qty="qty" :day="needed"
            @update:mode="value => setNeeded(value, neededDays)" @update:days="value => setNeeded(neededMode, value)" @update:qty="value => qty = value"
        />

        <v-alert v-if="error" type="warning" variant="tonal" density="compact" class="ps-gap">{{ error }}</v-alert>
        <v-alert v-if="basketWarning" type="warning" variant="tonal" density="compact" closable class="ps-gap" @click:close="basketWarning = ''">{{ basketWarning }}</v-alert>

        <!-- Warum es bei eBay, den Shops und der KI weitergeht (bleibt nach dem Ende der Suche stehen) -->
        <div v-if="whyText" class="ps-why ps-gap" aria-live="polite"><v-icon size="small" class="ps-why__icon">mdi-arrow-down-right</v-icon>{{ whyText }}</div>

        <!-- Wer wurde gefragt, was kam zurück -->
        <div v-if="sources.length" class="ps-sources" aria-live="polite">
            <v-chip
                v-for="s in sources" :key="s.id"
                size="small" variant="tonal" :color="chipColor(s)" :title="s.message || ''"
                :class="{ 'ps-sources__link': isSetupProblem(s) }"
                @click="isSetupProblem(s) && (sourcesOpen = true)"
            >
                <v-progress-circular v-if="!s.status" indeterminate size="12" width="2" class="ps-chip-spinner" />
                <v-icon v-else start size="x-small">{{ s.status === 'ok' ? (s.offers ? 'mdi-check' : 'mdi-minus') : 'mdi-alert' }}</v-icon>
                {{ s.name }}<template v-if="chipText(s)">: {{ chipText(s) }}</template>
            </v-chip>
        </div>
        <div v-if="aiRunning" class="ps-muted ps-gap">{{ t('PartSearch.aiRunning') }}</div>

        <!-- Suche im eigenen Browser: Erweiterung fehlt oder der Benutzer ist im Portal nicht angemeldet -->
        <v-alert v-if="needExtension.length" type="info" variant="tonal" density="compact" class="ps-gap">
            {{ t(extension.ready ? 'PartSearch.help.extension_old' : 'PartSearch.client.missing', { names: needExtension.map(s => s.name).join(', ') }) }}
            <part-search-extension-steps class="ps-gap" />
        </v-alert>
        <v-alert v-for="s in needLogin" :key="'login' + s.id" type="info" variant="tonal" density="compact" class="ps-gap">
            {{ t('PartSearch.client.login', { name: s.name }) }}
            <template #append>
                <v-btn
                    size="small" variant="text" prepend-icon="mdi-open-in-new" :href="s.url" target="_blank" rel="noopener noreferrer"
                    :title="t('PartSearch.client.openPortal')" :aria-label="t('PartSearch.client.openPortal')"
                >
                    {{ t('PartSearch.client.openPortal') }}
                </v-btn>
            </template>
        </v-alert>

        <v-alert v-if="started && !running && !sources.length && !own.length && isNumber" type="info" variant="tonal" density="compact" class="ps-gap">
            {{ t('PartSearch.noSources') }}
            <template v-if="canManage" #append>
                <v-btn size="small" variant="text" :title="t('PartSearch.manage')" :aria-label="t('PartSearch.manage')" @click="sourcesOpen = true">{{ t('PartSearch.manage') }}</v-btn>
            </template>
        </v-alert>

        <!-- Die Suche mit KI ist nicht eingerichtet: sonst bliebe die Seite ohne Erklärung leer -->
        <v-alert v-if="aiMissing" type="info" variant="tonal" density="compact" class="ps-gap">{{ t('PartSearch.aiNotSetUp') }}</v-alert>

        <!-- Was die KI zum Teil sagt; die Nummern lassen sich gleich weitersuchen -->
        <div v-if="ai && (ai.part || ai.notes || ai.numbers.length || aiSources.length)" class="ps-ai ps-gap">
            <div><v-icon size="small" class="ps-ai__icon">mdi-creation-outline</v-icon><strong>{{ ai.part || 'Claude' }}</strong></div>
            <div v-if="ai.notes">{{ ai.notes }}</div>
            <div v-if="ai.numbers.length" class="ps-ai__numbers">
                <span class="ps-muted">{{ t('PartSearch.aiNumbers') }}</span>
                <v-btn
                    v-for="n in ai.numbers" :key="n.number" size="small" variant="outlined" class="text-none"
                    :title="n.note" :disabled="running" @click="search(n.number)"
                >{{ n.number }}<span class="ps-muted ps-ai__brand">{{ n.oe ? t('PartSearch.original') : n.brand }}</span></v-btn>
            </div>
            <!-- Seiten, auf die sich die Antwort der KI stützt -->
            <div v-if="aiSources.length" class="ps-ai__sources">
                <span class="ps-muted">{{ t('PartSearch.aiSources') }}</span>
                <ul>
                    <li v-for="source in aiSources" :key="source.url">
                        <a :href="source.url" target="_blank" rel="noopener noreferrer" :title="source.url">{{ source.label }}</a>
                    </li>
                </ul>
            </div>
            <div class="ps-muted">{{ t('PartSearch.aiCheck') }}</div>
        </div>

        <v-table v-if="rows.length" density="compact" class="ps-gap ps-table">
            <thead>
                <tr>
                    <th>{{ t('PartSearch.col.supplier') }}</th>
                    <th>{{ t('PartSearch.col.number') }}</th>
                    <th>{{ t('PartSearch.col.description') }}</th>
                    <th>{{ t('PartSearch.col.stock') }}</th>
                    <th>{{ t('PartSearch.col.arrival') }}</th>
                    <th class="text-right">{{ t('PartSearch.col.cost') }}</th>
                    <th />
                </tr>
            </thead>
            <tbody>
                <tr v-for="row in rows" :key="row.key" :class="{ 'ps-table__off': row.available === false }">
                    <td>
                        {{ row.supplier }}
                        <span v-if="row.key === recommendedKey" class="ps-badge">{{ t('PartSearch.recommended') }}</span>
                        <span v-if="isOther(row)" class="ps-badge ps-badge--other" :title="t('PartSearch.otherNumberHint')">{{ t('PartSearch.otherNumber') }}</span>
                        <div v-if="row.condition" class="ps-muted">{{ row.condition }}</div>
                        <a v-if="row.stage && row.stage !== 1 && row.url" :href="row.url" target="_blank" rel="noopener noreferrer" class="ps-link" :title="row.url">{{ linkText(row.url) }}</a>
                    </td>
                    <td>
                        {{ row.number || '–' }}
                        <div v-if="row.brand && !row.ownPart" class="ps-muted">{{ row.brand }}</div>
                    </td>
                    <td>{{ row.description }}</td>
                    <td><part-search-stock :offer="row" :qty="qty" /></td>
                    <td><part-search-arrival :offer="row" :needed="needed" :qty="qty" /></td>
                    <td class="text-right text-no-wrap">
                        {{ row.price === null ? (row.price_original === null ? '–' : `${formatNumber(row.price_original, locale)} ${row.currency}`) : `${formatNumber(row.price, locale)} €` }}
                        <div v-if="row.shipping" class="ps-muted">{{ t('PartSearch.shipping', { price: formatNumber(row.shipping, locale) }) }}</div>
                        <div v-if="row.list_price" class="ps-muted">{{ t('PartSearch.listPrice', { price: formatNumber(row.list_price, locale) }) }}</div>
                    </td>
                    <td class="text-right text-no-wrap">
                        <v-btn
                            v-if="row.link" :href="row.link" target="_blank" rel="noopener noreferrer"
                            icon="mdi-open-in-new" size="small" variant="text" :title="t('PartSearch.open')" :aria-label="t('PartSearch.open')"
                        />
                        <v-btn
                            size="small" :color="taken.has(row.key) ? 'success' : 'primary'" variant="tonal" :prepend-icon="taken.has(row.key) ? 'mdi-check' : 'mdi-plus'"
                            :title="t(taken.has(row.key) ? 'PartSearch.taken' : 'PartSearch.take')" :aria-label="t(taken.has(row.key) ? 'PartSearch.taken' : 'PartSearch.take')" @click="offer = row"
                        >
                            {{ t(taken.has(row.key) ? 'PartSearch.taken' : 'PartSearch.take') }}
                        </v-btn>
                    </td>
                </tr>
            </tbody>
        </v-table>
        <div v-else-if="started && !running && !error" class="ps-muted ps-gap">{{ t('PartSearch.nothing') }}</div>

        <div v-if="started && !running" class="ps-sources">
            <v-btn
                v-if="hiddenCount" size="small" variant="text" :title="showAll ? t('PartSearch.hideUnavailable') : t('PartSearch.showUnavailable', { count: hiddenCount })"
                :aria-label="showAll ? t('PartSearch.hideUnavailable') : t('PartSearch.showUnavailable', { count: hiddenCount })" @click="showAll = !showAll"
            >
                {{ showAll ? t('PartSearch.hideUnavailable') : t('PartSearch.showUnavailable', { count: hiddenCount }) }}
            </v-btn>
            <v-btn
                v-if="webPossible && !asked.web" size="small" variant="text" prepend-icon="mdi-cart-outline"
                :title="t('PartSearch.alsoWeb')" :aria-label="t('PartSearch.alsoWeb')" @click="more('web')"
            >{{ t('PartSearch.alsoWeb') }}</v-btn>
            <v-btn
                v-if="aiPossible && !asked.ai" size="small" variant="text" prepend-icon="mdi-creation-outline"
                :title="t('PartSearch.askAi')" :aria-label="t('PartSearch.askAi')" @click="more('ai')"
            >{{ t('PartSearch.askAi') }}</v-btn>
        </div>

        <part-search-take-dialog
            :offer="offer" :markup="markup" :taxzone-id="taxzoneId" :transdate="transdate" :needed="needed" :qty="qty" :source="offerSource"
            :other-number="!!offer && isOther(offer)" :searched="searched"
            @close="offer = null" @taken="onTaken"
        />
        <part-search-sources-dialog v-model="sourcesOpen" @changed="reloadBasket" />
        <part-search-basket-dialog v-if="basket" v-model="basketOpen" />
    </section-card>
</template>

<script setup>
import { computed, defineAsyncComponent, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import PartSearchStock from './part-search-stock.vue'
import PartSearchTakeDialog from './part-search-take.dialog.vue'
import PartSearchSourcesDialog from './part-search-sources.dialog.vue'
import PartSearchExtensionSteps from './part-search-extension.steps.vue'
import PartSearchNeeded from './part-search-needed.vue'
import PartSearchArrival from './part-search-arrival.vue'
import { formatNumber } from '@/core/utils/numberFormat.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as alerts from '@/core/utils/alerts.js'
import { partSearchStream, partSearchCall, partSearchErrorText, searchInBrowser, extension, watchExtension, PartSearchSessionChanged } from '../composables/usePartSearch.js'
import { basket, calendar, loadBasket, refreshCalendarIfStale, addToBasket, neededDate, daysUntil, dayLabel, offerArrival, roundFine, bindPartSearchSession, partSearchEpoch, normalizeNumber as normalize } from '../composables/usePartSearchBasket.js'

const PartSearchBasketDialog = defineAsyncComponent(() => import('./part-search-basket.dialog.vue'))

// So weit reicht der Kalender der Datenbank
const MAX_DAYS = 60

// Feiertage gelten je Firma (Standort): die Karte holt sie einmal je Sitzung, damit die Datenbank Arbeitstage richtig rechnet
let holidaysFor = -1

const props = defineProps({
    carId: { type: [Number, String], default: null },
    taxzoneId: { type: [Number, String], default: null },
    transdate: { type: String, default: '' },
    // Liefertermin des Auftrags (JJJJ-MM-TT): Vorgabe für „gebraucht bis“
    reqdate: { type: String, default: '' },
})
const emit = defineEmits(['take'])

const { t, locale } = useI18n()
const oserp = oserpStore()
bindPartSearchSession(oserp.session)
const canManage = computed(() => oserp.checkPermission(['customer_vendor_edit', 'customer_vendor_all_edit']))

const query = ref('')
// Das Kreuz im Feld setzt den Wert auf null: nie query.value direkt kürzen
const queryText = () => String(query.value ?? '').trim()
const streaming = ref(false)
// Suchen im eigenen Browser, die noch laufen: Quelle → Abbruch
const browserJobs = reactive(new Map())
const running = computed(() => streaming.value || browserJobs.size > 0)
// Alle Stufen sind durch (ohne Abbruch und ohne Fehler): erst dann wird ein Angebot empfohlen
const complete = ref(false)
const started = ref(false)
const isNumber = ref(true)
const error = ref('')
const sources = ref([])     // {id, name, vendor_id, url, status, offers (Anzahl), message}
const offers = ref([])
const own = ref([])
// Warum die zweite Stufe gestartet ist: {kind, qty, needed}, bleibt bis zur nächsten Suche
const why = ref(null)
// Die Nummer, nach der gesucht wurde (der Eingabewert kann sich danach ändern)
const searched = ref('')
const ai = ref(null)
const companyMarkup = ref(null)
const aiPossible = ref(false)
const aiKnown = ref(false)   // der Server hat gesagt, ob die KI eingerichtet ist (Ereignis done)
const webPossible = ref(false)
const asked = reactive({ web: false, ai: false })
const showAll = ref(false)
const offer = ref(null)
const taken = reactive(new Set())
const sourcesOpen = ref(false)
const basketOpen = ref(false)
const basketWarning = ref('')
// „Gebraucht bis“: sofort, morgen oder in n Tagen
const neededMode = ref('tomorrow')
const neededDays = ref(3)
// Menge, für die die Ankunft gerechnet wird; wird nicht gespeichert
const qty = ref(1)
let neededTouched = false
let neededSaver = null
// Sitzung, in der die wartende Speicherung angestoßen wurde
let neededSaverEpoch = 0
// Ob irgendeine Stufe etwas Rechtzeitiges gefunden hat (Antwort des Servers, nicht eigene Rechnung)
let hit = false
let controller = null
let counter = 0
// Stufe, die der Server offen gelassen hat, bis die Suchen im eigenen Browser fertig sind
let pending = null
// Zählt hoch, sobald abgebrochen oder neu gesucht wird: verspätete Antworten gehören dann nicht mehr dazu
let round = 0
// Die Lieferanten sind nicht zu Ende gefragt worden (Abbruch, abgerissene Verbindung): keine Empfehlung, auch nicht, wenn der Benutzer
// danach von Hand eine weitere Stufe wählt
let incomplete = false

// Zuletzt benutzter Aufschlag des Mitarbeiters, sonst der in der Firma übliche
const markup = computed(() => {
    const own = oserp.getConfigValue('part_search_markup', null)
    return own === null || own === '' ? companyMarkup.value : Number(own)
})

const aiRunning = computed(() => sources.value.some(s => s.id === 'ai' && !s.status))
const needExtension = computed(() => sources.value.filter(s => ['extension_missing', 'extension_old'].includes(s.status)))
const needLogin = computed(() => sources.value.filter(s => s.status === 'portal_login' && s.url))

// Ohne Kalender (Datenbank noch nicht aktualisiert) gibt es kein „gebraucht bis“
const needed = computed(() => {
    if (!basket.value) return null
    return neededDate(neededMode.value === 'now' ? 0 : neededMode.value === 'tomorrow' ? 1 : Math.max(1, Math.min(MAX_DAYS, Math.round(neededDays.value) || 1)))
})

const compare = (a, b) => (a < b ? -1 : a > b ? 1 : 0)
// Rang einer Quelle: erst die Stufe (Lieferant vor Shop vor KI), dann die vom Benutzer festgelegte Reihenfolge
const rankOf = o => {
    const source = sources.value.find(s => s.id === o.sourceId)
    return [source?.stage ?? o.stage ?? Infinity, source?.priority ?? Infinity]
}
// Stückpreis mit anteiligem Versand: der Versand gilt je Bestellung, nicht je Stück
const totalOf = (o, count = qty.value) => (o.price === null ? Infinity : o.price + (o.shipping || 0) / Math.max(1, Number(count) || 1))
/**
 * 0 eigener Bestand, der für die Menge reicht, 1 lieferbar und rechtzeitig, 2 lieferbar mit unbekannter Ankunft,
 * 3 zu spät oder die Menge reicht nicht, 4 nicht lieferbar
 */
function groupOf(o, info) {
    if (o.available === false) return 4
    if (o.ownPart) return o.available && Number(o.stock) >= qty.value ? 0 : 3
    if (info.short) return 3
    if (!info.arrival) return 2
    return needed.value && info.arrival > needed.value ? 3 : 1
}

// Ankunft und „reicht nicht“ je Zeile, für die eingetragene Menge (die Liste rechnet sofort mit, ohne neue Suche)
const infos = computed(() => new Map([...own.value, ...offers.value].map(o => [o.key, offerArrival(o, qty.value)])))
const groupOfRow = o => groupOf(o, infos.value.get(o.key))

const sorted = computed(() => [...own.value, ...offers.value]
    .map(o => ({ o, group: groupOfRow(o) }))
    .sort((a, b) => a.group - b.group || Number(b.o.exact) - Number(a.o.exact) || compare(rankOf(a.o)[0], rankOf(b.o)[0]) || compare(rankOf(a.o)[1], rankOf(b.o)[1]) || compare(totalOf(a.o), totalOf(b.o)))
    .map(entry => entry.o))
// Nicht Lieferbares nur zeigen, wenn es sonst nichts gibt oder der Benutzer es will
const hiddenCount = computed(() => {
    const off = sorted.value.filter(o => o.available === false).length
    return off < sorted.value.length ? off : 0
})
const rows = computed(() => (hiddenCount.value && !showAll.value ? sorted.value.filter(o => o.available !== false) : sorted.value))
// Bei der Suche nach einer Nummer: gibt es Zeilen mit genau dieser Nummer, sind alle anderen „Andere Nummer“
const hasWanted = computed(() => isNumber.value && sorted.value.some(o => o.exact === true))
const isOther = o => hasWanted.value && o.exact === false
// Die Suche ist fertig: kein Lieferant, Shop, Browser und keine KI mehr unterwegs
const searchDone = computed(() => started.value && complete.value && !running.value && !sources.value.some(s => !s.status))
// Empfohlen wird nur nach dem Ende der Suche, und nur ein Treffer mit der gesuchten Nummer, sobald es so einen gibt:
// ist der nicht rechtzeitig lieferbar, bekommt keine Zeile die Empfehlung
const recommendedKey = computed(() => {
    if (!searchDone.value) return null
    const first = hasWanted.value ? rows.value.find(o => !isOther(o)) : rows.value[0]
    return first && groupOfRow(first) <= 1 ? first.key : null
})
// KI-Fundstellen: nur http und https, mit Titel, sonst dem Namen des Servers
const aiSources = computed(() => (ai.value?.sources || []).slice(0, 8).flatMap(source => {
    try {
        const url = new URL(String(source?.url || ''))
        if (!['http:', 'https:'].includes(url.protocol)) return []
        return [{ url: url.href, label: String(source.title || '').trim() || url.hostname.replace(/^www\./, '') }]
    } catch {
        return []
    }
}))
// Nichts gefunden (oder nur eine Bezeichnung gesucht) und die KI ist nicht eingerichtet
// (auch wenn es Zeilen gibt, aber keine davon weiterhilft: keine in Gruppe 0 oder 1)
const aiMissing = computed(() => started.value && !running.value && !error.value && aiKnown.value && !aiPossible.value
    && (!rows.value.length || !isNumber.value || !rows.value.some(o => groupOfRow(o) <= 1)))

// Die Stufen, die nach den Lieferanten wirklich laufen
const whyText = computed(() => {
    if (!why.value) return ''
    const web = sources.value.some(s => s.stage === 2)
    const withAi = sources.value.some(s => s.id === 'ai')
    if (!web && !withAi) return ''
    const where = t(`PartSearch.stageWhere.${web && withAi ? 'all' : web ? 'web' : 'ai'}`)
    return t(`PartSearch.stageWhy.${why.value.kind}`, { where, qty: why.value.qty, day: dayLabel(why.value.needed, t, locale.value) })
})
const offerSource = computed(() => sources.value.find(s => s.id === offer.value?.sourceId) || null)

function reset() {
    stop()
    incomplete = false
    started.value = false
    error.value = ''
    sources.value = []
    offers.value = []
    own.value = []
    why.value = null
    complete.value = false
    ai.value = null
    aiKnown.value = false
    showAll.value = false
    asked.web = asked.ai = false
    hit = false
}

function stop() {
    if (streaming.value || browserJobs.size || pending) incomplete = true
    round++
    complete.value = false
    controller?.abort()
    controller = null
    streaming.value = false
    for (const cancel of browserJobs.values()) cancel()
    browserJobs.clear()
    pending = null
    // Wer noch nicht geantwortet hat, dreht sonst für immer
    sources.value = sources.value.filter(s => s.status)
}

/** Server und Browser sind fertig: aufräumen und, wenn nichts Lieferbares dabei war, die nächste Stufe holen */
function settle() {
    if (streaming.value || browserJobs.size) return
    sources.value = sources.value.filter(s => s.status)
    const next = pending
    pending = null
    // Ob etwas Brauchbares dabei ist, sagt der Server (Treffer-Regel mit „gebraucht bis“), nicht die Karte
    if (next && !error.value && !hit && !own.value.some(o => o.available && Number(o.stock) >= searchQty)) more(next, true)
    else complete.value = !error.value && !incomplete
}

/**
 * Warum die zweite Stufe startet, aus den Zeilen der Lieferanten (Stufe 1) und ihren Gruppen:
 * nichts gefunden (oder alle nicht erreichbar), nicht lieferbar, Menge nicht gedeckt, zu spät, sonst unklar
 */
function whyKind() {
    const list = offers.value.filter(o => o.stage === 1)
    if (!list.length) {
        const suppliers = sources.value.filter(s => s.stage === 1)
        return suppliers.length && suppliers.every(s => s.status !== 'ok') ? 'error' : 'none'
    }
    const open = list.filter(o => o.available !== false)
    if (!open.length) return 'unavailable'
    if (open.some(o => infos.value.get(o.key)?.short)) return 'short'
    return open.some(o => groupOfRow(o) === 3) ? 'late' : 'unclear'
}

// Tag und Menge, mit denen die laufende Suche gestartet wurde (alle Stufen gehen mit ihnen an den Server)
let searchNeeded = null
let searchQty = 1

async function search(number) {
    if (number) query.value = number
    if (queryText().length < 3) return
    const epoch = partSearchEpoch.value
    // Ist der Tag der Datenbank nicht mehr der des Browsers, erst den Kalender erneuern, bevor „gebraucht bis“ gerechnet wird
    await refreshCalendarIfStale()
    // Hat währenddessen die Sitzung gewechselt, gehört die Suche zur alten Firma
    if (partSearchEpoch.value !== epoch) return
    reset()
    started.value = true
    searchNeeded = needed.value
    searchQty = qty.value
    searched.value = queryText()
    await stream({})
}

/**
 * Nächste Stufe holen
 *
 * @param {string} from 'web' (Shops und Claude) oder 'ai'
 * @param {boolean} [auto] die Suche ist von selbst weitergegangen (nur dann nennt die Karte den Grund); false: der Benutzer hat die Stufe gewählt
 */
async function more(from, auto = false) {
    asked[from] = true
    // „web“ meint Shops und Claude zugleich
    if (from === 'web') asked.ai = true
    await stream({ from }, auto)
}

async function stream(params, auto = false) {
    const current = controller = new AbortController()
    streaming.value = true
    complete.value = false
    pending = null
    error.value = ''
    try {
        await partSearchStream({ query: queryText(), c_id: Number(props.carId) || 0, ...(searchNeeded ? { needed: searchNeeded } : {}), qty: searchQty, ...params }, event => { if (controller === current) onEvent(event, params, auto) }, current.signal)
    } catch (e) {
        if (e.name !== 'AbortError' && controller === current) {
            error.value = partSearchErrorText(e, t)
            incomplete = true
        }
    } finally {
        if (controller === current) {
            controller = null
            streaming.value = false
            settle()
        }
    }
}

/**
 * Quelle im eigenen Browser: Die Erweiterung sucht im Portal, der Server liest
 * aus dessen Antworten die Angebote
 */
async function searchBrowserSource(id, job) {
    const mine = round
    const number = queryText()
    const run = searchInBrowser({ ...job, number })
    browserJobs.set(id, run.cancel)
    let result
    try {
        const capture = await run.promise
        const answer = await partSearchCall('readPartSearchCapture', { id, query: number, capture, qty: searchQty, ...(searchNeeded ? { needed: searchNeeded } : {}) })
        result = { status: 'ok', message: '', list: answer.offers || [], hit: !!answer.hit }
    } catch (e) {
        result = { status: e.status || 'failed', message: partSearchErrorText(e, t), list: [] }
    }
    if (mine !== round) return
    if (result.hit) hit = true
    browserJobs.delete(id)
    const source = sources.value.find(s => s.id === id)
    if (source) Object.assign(source, { status: result.status, message: result.message, offers: result.list.length })
    offers.value.push(...result.list.map(o => offerRow(o, source)))
    settle()
}

function onEvent(event, params, auto = false) {
    if (event.type === 'start') {
        isNumber.value = event.is_number
        if (event.markup !== null && event.markup !== undefined) companyMarkup.value = event.markup
        if (!params.from) own.value = event.own.map(ownRow)
        addSources(event.sources)
    }
    if (event.type === 'stage') {
        asked[event.stage] = true
        // Der Grund gilt für jede Weitersuche ohne Knopfdruck: die Stufe im ersten Strom (der Server startet sie selbst) und die von selbst
        // angestoßene. Wählt der Benutzer die Stufe (more mit from, nicht auto), gibt es keine Begründung.
        if (!why.value && (auto || !params.from)) why.value = { kind: whyKind(), qty: searchQty, needed: searchNeeded }
        addSources(event.sources)
    }
    if (event.type === 'source') {
        const source = sources.value.find(s => s.id === event.id)
        if (source) Object.assign(source, { status: event.status, message: event.message, offers: event.offers.length })
        offers.value.push(...event.offers.map(o => offerRow(o, source)))
        if (event.id === 'ai' && event.status === 'ok') ai.value = { part: event.part, notes: event.notes, numbers: event.numbers || [], sources: Array.isArray(event.sources) ? event.sources : [] }
    }
    if (event.type === 'done') {
        if (event.hit) hit = true
        aiPossible.value = event.ai_possible
        aiKnown.value = true
        webPossible.value = event.web_possible && isNumber.value
        pending = event.pending || null
    }
}

function addSources(list) {
    const known = new Set(list.map(s => s.id))
    sources.value = [...sources.value.filter(s => !known.has(s.id)), ...list.map(s => ({ ...s, status: '', message: '', offers: 0 }))]
    offers.value = offers.value.filter(o => !known.has(o.sourceId))
    for (const s of list) if (s.client) searchBrowserSource(s.id, s.client)
}

const offerRow = (o, source) => ({
    ...o, key: 'o' + (++counter), sourceId: source?.id, stage: source?.stage, vendor_id: source?.vendor_id || null,
    supplier: o.shop || source?.name || '', link: o.url || source?.url || null,
})
const ownRow = p => ({
    key: 'p' + p.id, ownPart: true, supplier: t('PartSearch.own'), number: p.partnumber, brand: '', description: p.description,
    price: Number(p.lastcost) || null, price_original: Number(p.lastcost) || null, currency: 'EUR', list_price: null, shipping: null,
    available: p.onhand > 0, stock: p.onhand, availability: '', delivery: '', condition: '', exact: true, sellprice: Number(p.sellprice) || 0,
    vendor_id: null, link: null, arrival: null, tiers: [],
})

/** Adresse als lesbarer Text: Host und gekürzter Pfad */
function linkText(url) {
    try {
        const { hostname, pathname, search } = new URL(url)
        const path = `${pathname === '/' ? '' : pathname}${search}`
        return hostname.replace(/^www\./, '') + (path.length > 32 ? `${path.slice(0, 31)}…` : path)
    } catch {
        return String(url).slice(0, 40)
    }
}

const isNumericId = id => /^\d+$/.test(String(id ?? ''))
// Stückpreise mit Versandanteil nicht auf Cent runden: Menge mal Preis soll den Warenwert samt Versand ergeben
const fine = roundFine

/** Dasselbe Teil bei anderen Quellen der Trefferliste: je Quelle das günstigste, höchstens 10 */
function alternativesFor(taken, count) {
    const wanted = normalize(taken.number)
    if (!wanted) return []
    const best = new Map()
    for (const o of offers.value) {
        if (o.sourceId === taken.sourceId || !isNumericId(o.sourceId) || o.available === false || o.price === null || normalize(o.number) !== wanted) continue
        if (!best.has(o.sourceId) || totalOf(o, count) < totalOf(best.get(o.sourceId), count)) best.set(o.sourceId, o)
    }
    return [...best.values()].sort((a, b) => totalOf(a, count) - totalOf(b, count)).slice(0, 10).map(o => ({
        source_id: Number(o.sourceId), supplier: o.supplier, number: o.number, brand: o.brand || '',
        price: fine(totalOf(o, count)), url: o.url || null, tiers: o.tiers || [],
    }))
}

/** Übernommenes Teil in den Bestellkorb legen, sobald die Position im Auftrag gespeichert ist */
async function placeInBasket(taken, article, form, { oe_id, orderitem_id }) {
    basketWarning.value = ''
    try {
        await addToBasket({
            ...(isNumericId(taken.sourceId) ? { source_id: Number(taken.sourceId) } : {}),
            supplier: taken.supplier, parts_id: article.id, number: form.number, brand: taken.brand || '', description: form.description,
            qty: form.qty, price: form.cost, url: taken.url || null, tiers: taken.tiers || [], alternatives: alternativesFor(taken, form.qty),
            oe_id, orderitem_id, ...(needed.value ? { needed_date: needed.value } : {}),
        })
        alerts.success(t('PartSearch.basketButton.added', { name: taken.supplier }))
    } catch (e) {
        // Die Sitzung hat gewechselt: der Vorgang gehört zur alten Firma, nichts anzeigen
        if (e instanceof PartSearchSessionChanged) return
        basketWarning.value = t('PartSearch.basketButton.failed', { error: partSearchErrorText(e, t) })
    }
}

/** Vorgabe für „gebraucht bis“: Liefertermin des Auftrags, sonst die letzte Wahl, sonst morgen */
function initNeeded() {
    if (neededTouched || !basket.value) return
    // Letzter Arbeitstag auf oder vor dem Liefertermin (neededDate rechnet sonst auf den Tag danach)
    const due = props.reqdate ? [...(calendar.value?.workdays || [])].reverse().find(day => day <= props.reqdate) || props.reqdate : null
    const left = due ? daysUntil(due) : null
    const stored = String(oserp.getConfigValue('part_search_needed', '') || '')
    // Hat der Auftrag einen Liefertermin, bestimmt er die Vorgabe: überfällig oder heute → sofort, morgen → morgen,
    // ab übermorgen → in n Tagen. Die gespeicherte letzte Wahl gilt nur ohne Liefertermin.
    if (left !== null) {
        if (left <= 0) neededMode.value = 'now'
        else if (left === 1) neededMode.value = 'tomorrow'
        else {
            neededMode.value = 'days'
            neededDays.value = Math.min(MAX_DAYS, left)
        }
    } else if (stored === 'now' || stored === 'tomorrow') {
        neededMode.value = stored
    } else if (/^days:\d+$/.test(stored)) {
        neededMode.value = 'days'
        neededDays.value = Math.max(1, Math.min(MAX_DAYS, Number(stored.slice(5))))
    } else {
        neededMode.value = 'tomorrow'
    }
}

/** Wahl des Benutzers übernehmen und merken (der Tagesstand verzögert, damit nicht jede Ziffer gespeichert wird) */
function setNeeded(mode, days) {
    neededTouched = true
    neededMode.value = mode
    neededDays.value = days
    clearTimeout(neededSaver)
    neededSaverEpoch = partSearchEpoch.value
    neededSaver = setTimeout(flushNeeded, 600)
}

/** Die gewählte Einstellung sofort speichern */
function flushNeeded() {
    neededSaver = null
    // Eine Wahl aus der alten Sitzung gehört nicht in die neue
    if (neededSaverEpoch !== partSearchEpoch.value) return
    const mode = neededMode.value
    oserp.setConfigValue('part_search_needed', mode === 'days' ? `days:${Math.max(1, Math.min(MAX_DAYS, Math.round(neededDays.value) || 1))}` : mode)
}
watch(() => props.reqdate, initNeeded)

/** Holt die Feiertage des Jahres (und ab November des nächsten) für die Arbeitstage-Rechnung der Datenbank */
async function ensureHolidays() {
    const epoch = partSearchEpoch.value
    if (holidaysFor === epoch) return
    holidaysFor = epoch
    const now = new Date()
    const years = now.getMonth() >= 10 ? [now.getFullYear(), now.getFullYear() + 1] : [now.getFullYear()]
    await Promise.allSettled(years.map(year => axios.post('/api/calendar/', { action: 'getPublicHolidays', year })))
    await loadBasket().catch(() => {})
}

/** Lieferanten-Dialog hat Reihenfolge, Mindestbestellwert oder Lieferzeit geändert: Korb neu laden */
const reloadBasket = () => loadBasket().catch(() => { /* altes Schema: ohne Bestellkorb */ })

const isSetupProblem = s => canManage.value && ['login_failed', 'bot_blocked', 'not_configured', 'recipe_error'].includes(s.status) && s.id !== 'ai'
const chipColor = s => (!s.status ? undefined : s.status !== 'ok' ? 'warning' : (s.offers ? 'success' : undefined))
const chipText = s => (!s.status ? '' : s.status !== 'ok' ? t(`PartSearch.status.${s.status}`, s.message || '') : t('PartSearch.hits', { count: s.offers }, s.offers))

function onTaken({ article, markup: used, order, form }) {
    const takenOffer = offer.value
    taken.add(takenOffer.key)
    if (used !== null && used !== markup.value) oserp.setConfigValue('part_search_markup', String(used))
    offer.value = null
    // Die Faktura ruft placed auf, sobald die Position gespeichert ist; erst dann gibt es die Auftragsposition für den Bestellkorb
    emit('take', article, !order ? () => {} : details => {
        if (details) return placeInBasket(takenOffer, article, form, details)
        basketWarning.value = t('PartSearch.basketButton.noPosition')
        return undefined
    })
}

onMounted(async () => {
    watchExtension()
    try { await loadBasket() } catch { /* Datenbank-Update steht aus: ohne Bestellkorb und „gebraucht bis“ */ }
    initNeeded()
    ensureHolidays()
})
// Benutzer oder Firma wechseln (ohne die Seite neu zu laden): Suche, Treffer und Auswahl gehören zur alten Firma
watch(partSearchEpoch, () => {
    reset()
    query.value = ''
    offer.value = null
    taken.clear()
    basketWarning.value = ''
    basketOpen.value = false
    sourcesOpen.value = false
    companyMarkup.value = null
    aiPossible.value = false
    webPossible.value = false
    neededTouched = false
    clearTimeout(neededSaver)
    neededSaver = null
    if (oserp.session.user) loadBasket().catch(() => {}).then(initNeeded).then(ensureHolidays)
})

onBeforeUnmount(() => {
    stop()
    if (neededSaver) {
        clearTimeout(neededSaver)
        flushNeeded()
    }
})
</script>

<style scoped>
.ps-search {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
}

.ps-search__input {
    flex: 1 1 auto;
}

.ps-gap {
    margin-top: var(--oserp-gap);
}

.ps-muted {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.ps-sources {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap);
}

.ps-sources:empty {
    display: none;
}

.ps-sources__link {
    cursor: pointer;
}

.ps-basket-btn {
    margin-right: var(--oserp-gap-sm);
}

.ps-basket-count {
    margin-left: var(--oserp-gap-sm);
}

.ps-chip-spinner {
    margin-right: var(--oserp-gap-sm);
}

.ps-ai__icon {
    margin-inline-end: var(--oserp-gap-xs);
}

.ps-ai__brand {
    margin-inline-start: var(--oserp-gap-xs);
}

.ps-ai__sources ul {
    margin: var(--oserp-gap-xs) 0 0;
    padding-left: var(--oserp-gap-xl);
    font-size: 0.875rem;
}

.ps-ai {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-primary-faint);
}

.ps-ai__numbers {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.ps-table {
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
}

.ps-badge {
    display: inline-block;
    margin-left: var(--oserp-gap-xs);
    padding: 0 var(--oserp-gap-sm);
    border-radius: var(--oserp-radius-sm);
    background: rgb(var(--v-theme-success));
    color: rgb(var(--v-theme-on-success));
    font-size: 0.75rem;
    font-weight: var(--oserp-section-title-weight);
}

.ps-badge--other {
    background: rgb(var(--v-theme-warning));
    color: rgb(var(--v-theme-on-warning));
    cursor: help;
}

.ps-why {
    font-size: 0.875rem;
    color: var(--oserp-text-muted);
}

.ps-why__icon {
    margin-inline-end: var(--oserp-gap-xs);
}

.ps-link {
    display: block;
    max-width: 16rem;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-size: 0.8125rem;
    color: var(--oserp-primary);
}

.ps-table__off {
    color: var(--oserp-text-muted);
}
</style>
