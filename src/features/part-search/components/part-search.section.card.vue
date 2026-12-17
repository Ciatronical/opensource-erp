<!-- src/features/part-search/components/part-search.section.card.vue -->
<!--
    Online-Teilesuche im Auftrag (LxCars, Schalter feature_part_search).

    Teilenummer eingeben → alle Lieferanten werden gleichzeitig gefragt, jede
    Antwort erscheint sofort. Ist nichts lieferbar, geht es von selbst weiter zu
    eBay und anderen Shops, zuletzt zu Claude. Eine Bezeichnung („Bremsscheibe
    vorne“) beantwortet Claude mit passenden Teilenummern zum Fahrzeug.
-->
<template>
    <section-card :title="t('PartSearch.title')" icon="mdi-magnify-scan">
        <template v-if="canManage" #actions>
            <v-btn size="small" variant="text" prepend-icon="mdi-store-cog-outline" @click="sourcesOpen = true">{{ t('PartSearch.manage') }}</v-btn>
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
            <v-btn v-if="!running" type="submit" color="primary" variant="flat" :disabled="query.trim().length < 3">{{ t('PartSearch.search') }}</v-btn>
            <v-btn v-else variant="tonal" prepend-icon="mdi-stop" @click="stop">{{ t('PartSearch.stop') }}</v-btn>
        </form>

        <v-alert v-if="error" type="warning" variant="tonal" density="compact" class="ps-gap">{{ error }}</v-alert>

        <!-- Wer wurde gefragt, was kam zurück -->
        <div v-if="sources.length" class="ps-sources" aria-live="polite">
            <v-chip
                v-for="s in sources" :key="s.id"
                size="small" variant="tonal" :color="chipColor(s)" :title="s.message || ''"
                :class="{ 'ps-sources__link': isSetupProblem(s) }"
                @click="isSetupProblem(s) && (sourcesOpen = true)"
            >
                <v-progress-circular v-if="!s.status" indeterminate size="12" width="2" class="mr-2" />
                <v-icon v-else start size="x-small">{{ s.status === 'ok' ? (s.offers ? 'mdi-check' : 'mdi-minus') : 'mdi-alert' }}</v-icon>
                {{ s.name }}<template v-if="chipText(s)">: {{ chipText(s) }}</template>
            </v-chip>
        </div>
        <div v-if="aiRunning" class="ps-muted ps-gap">{{ t('PartSearch.aiRunning') }}</div>

        <v-alert v-if="started && !running && !sources.length && !own.length && isNumber" type="info" variant="tonal" density="compact" class="ps-gap">
            {{ t('PartSearch.noSources') }}
            <template v-if="canManage" #append>
                <v-btn size="small" variant="text" @click="sourcesOpen = true">{{ t('PartSearch.manage') }}</v-btn>
            </template>
        </v-alert>

        <!-- Was die KI zum Teil sagt; die Nummern lassen sich gleich weitersuchen -->
        <div v-if="ai && (ai.part || ai.notes || ai.numbers.length)" class="ps-ai ps-gap">
            <div><v-icon size="small" class="mr-1">mdi-creation-outline</v-icon><strong>{{ ai.part || 'Claude' }}</strong></div>
            <div v-if="ai.notes">{{ ai.notes }}</div>
            <div v-if="ai.numbers.length" class="ps-ai__numbers">
                <span class="ps-muted">{{ t('PartSearch.aiNumbers') }}</span>
                <v-btn
                    v-for="n in ai.numbers" :key="n.number" size="small" variant="outlined" class="text-none"
                    :title="n.note" :disabled="running" @click="search(n.number)"
                >{{ n.number }}<span class="ps-muted ml-1">{{ n.oe ? t('PartSearch.original') : n.brand }}</span></v-btn>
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
                    <th class="text-right">{{ t('PartSearch.col.cost') }}</th>
                    <th />
                </tr>
            </thead>
            <tbody>
                <tr v-for="row in rows" :key="row.key" :class="{ 'ps-table__off': row.available === false }">
                    <td>
                        {{ row.supplier }}
                        <div v-if="row.condition" class="ps-muted">{{ row.condition }}</div>
                    </td>
                    <td>
                        {{ row.number || '–' }}
                        <div v-if="row.brand && !row.ownPart" class="ps-muted">{{ row.brand }}</div>
                    </td>
                    <td>{{ row.description }}</td>
                    <td><part-search-stock :offer="row" /></td>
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
                        <v-btn size="small" :color="taken.has(row.key) ? 'success' : 'primary'" variant="tonal" :prepend-icon="taken.has(row.key) ? 'mdi-check' : 'mdi-plus'" @click="offer = row">
                            {{ t(taken.has(row.key) ? 'PartSearch.taken' : 'PartSearch.take') }}
                        </v-btn>
                    </td>
                </tr>
            </tbody>
        </v-table>
        <div v-else-if="started && !running && !error && (sources.length || own.length)" class="ps-muted ps-gap">{{ t('PartSearch.nothing') }}</div>

        <div v-if="started && !running" class="ps-sources">
            <v-btn v-if="hiddenCount" size="small" variant="text" @click="showAll = !showAll">
                {{ showAll ? t('PartSearch.hideUnavailable') : t('PartSearch.showUnavailable', { count: hiddenCount }) }}
            </v-btn>
            <v-btn v-if="webPossible && !asked.web" size="small" variant="text" prepend-icon="mdi-cart-outline" @click="more('web')">{{ t('PartSearch.alsoWeb') }}</v-btn>
            <v-btn v-if="aiPossible && !asked.ai" size="small" variant="text" prepend-icon="mdi-creation-outline" @click="more('ai')">{{ t('PartSearch.askAi') }}</v-btn>
        </div>

        <part-search-take-dialog :offer="offer" :markup="markup" :taxzone-id="taxzoneId" :transdate="transdate" @close="offer = null" @taken="onTaken" />
        <part-search-sources-dialog v-model="sourcesOpen" />
    </section-card>
</template>

<script setup>
import { computed, onBeforeUnmount, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import PartSearchStock from './part-search-stock.vue'
import PartSearchTakeDialog from './part-search-take.dialog.vue'
import PartSearchSourcesDialog from './part-search-sources.dialog.vue'
import { formatNumber } from '@/core/utils/numberFormat.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { partSearchStream } from '../composables/usePartSearch.js'

const props = defineProps({
    carId: { type: [Number, String], default: null },
    taxzoneId: { type: [Number, String], default: null },
    transdate: { type: String, default: '' },
})
const emit = defineEmits(['take'])

const { t, locale } = useI18n()
const oserp = oserpStore()
const canManage = computed(() => oserp.checkPermission(['customer_vendor_edit', 'customer_vendor_all_edit']))

const query = ref('')
const running = ref(false)
const started = ref(false)
const isNumber = ref(true)
const error = ref('')
const sources = ref([])     // {id, name, vendor_id, url, status, offers (Anzahl), message}
const offers = ref([])
const own = ref([])
const ai = ref(null)
const companyMarkup = ref(null)
const aiPossible = ref(false)
const webPossible = ref(false)
const asked = reactive({ web: false, ai: false })
const showAll = ref(false)
const offer = ref(null)
const taken = reactive(new Set())
const sourcesOpen = ref(false)
let controller = null
let counter = 0

// Zuletzt benutzter Aufschlag des Mitarbeiters, sonst der in der Firma übliche
const markup = computed(() => {
    const own = oserp.getConfigValue('part_search_markup', null)
    return own === null || own === '' ? companyMarkup.value : Number(own)
})

const aiRunning = computed(() => sources.value.some(s => s.id === 'ai' && !s.status))

const sorted = computed(() => {
    const rank = { true: 0, null: 1, false: 2 }
    const total = o => (o.price === null ? Infinity : o.price + (o.shipping || 0))
    return [...own.value, ...offers.value].sort((a, b) =>
        Number(b.ownPart && b.available) - Number(a.ownPart && a.available)
        || rank[a.available] - rank[b.available] || Number(b.exact) - Number(a.exact) || total(a) - total(b))
})
// Nicht Lieferbares nur zeigen, wenn es sonst nichts gibt oder der Benutzer es will
const hiddenCount = computed(() => {
    const off = sorted.value.filter(o => o.available === false).length
    return off < sorted.value.length ? off : 0
})
const rows = computed(() => (hiddenCount.value && !showAll.value ? sorted.value.filter(o => o.available !== false) : sorted.value))

function reset() {
    stop()
    started.value = false
    error.value = ''
    sources.value = []
    offers.value = []
    own.value = []
    ai.value = null
    showAll.value = false
    asked.web = asked.ai = false
}

function stop() {
    controller?.abort()
    controller = null
    running.value = false
    // Wer noch nicht geantwortet hat, dreht sonst für immer
    sources.value = sources.value.filter(s => s.status)
}

async function search(number) {
    if (number) query.value = number
    if ((query.value || '').trim().length < 3) return
    reset()
    started.value = true
    await stream({})
}

async function more(from) {
    asked[from] = true
    await stream({ from })
}

async function stream(params) {
    const current = controller = new AbortController()
    running.value = true
    error.value = ''
    try {
        await partSearchStream({ query: query.value.trim(), c_id: Number(props.carId) || 0, ...params }, event => { if (controller === current) onEvent(event, params) }, current.signal)
    } catch (e) {
        if (e.name !== 'AbortError' && controller === current) error.value = e.message
    } finally {
        if (controller === current) stop()
    }
}

function onEvent(event, params) {
    if (event.type === 'start') {
        isNumber.value = event.is_number
        if (event.markup !== null && event.markup !== undefined) companyMarkup.value = event.markup
        if (!params.from) own.value = event.own.map(ownRow)
        addSources(event.sources)
    }
    if (event.type === 'stage') {
        asked[event.stage] = true
        addSources(event.sources)
    }
    if (event.type === 'source') {
        const source = sources.value.find(s => s.id === event.id)
        if (source) Object.assign(source, { status: event.status, message: event.message, offers: event.offers.length })
        offers.value.push(...event.offers.map(o => offerRow(o, source)))
        if (event.id === 'ai' && event.status === 'ok') ai.value = { part: event.part, notes: event.notes, numbers: event.numbers || [] }
    }
    if (event.type === 'done') {
        aiPossible.value = event.ai_possible
        webPossible.value = event.web_possible && isNumber.value
    }
}

function addSources(list) {
    const known = new Set(list.map(s => s.id))
    sources.value = [...sources.value.filter(s => !known.has(s.id)), ...list.map(s => ({ ...s, status: '', message: '', offers: 0 }))]
    offers.value = offers.value.filter(o => !known.has(o.sourceId))
}

const offerRow = (o, source) => ({
    ...o, key: 'o' + (++counter), sourceId: source?.id, vendor_id: source?.vendor_id || null,
    supplier: o.shop || source?.name || '', link: o.url || source?.url || null,
})
const ownRow = p => ({
    key: 'p' + p.id, ownPart: true, supplier: t('PartSearch.own'), number: p.partnumber, brand: '', description: p.description,
    price: Number(p.lastcost) || null, price_original: Number(p.lastcost) || null, currency: 'EUR', list_price: null, shipping: null,
    available: p.onhand > 0, stock: p.onhand, availability: '', delivery: '', condition: '', exact: true, sellprice: Number(p.sellprice) || 0,
    vendor_id: null, link: null,
})

const isSetupProblem = s => canManage.value && ['login_failed', 'not_configured', 'recipe_error'].includes(s.status) && s.id !== 'ai'
const chipColor = s => (!s.status ? undefined : s.status !== 'ok' ? 'warning' : (s.offers ? 'success' : undefined))
const chipText = s => (!s.status ? '' : s.status !== 'ok' ? t(`PartSearch.status.${s.status}`, s.message || '') : t('PartSearch.hits', { count: s.offers }, s.offers))

function onTaken({ article, markup: used }) {
    taken.add(offer.value.key)
    if (used !== null && used !== markup.value) oserp.setConfigValue('part_search_markup', String(used))
    offer.value = null
    emit('take', article)
}

onBeforeUnmount(() => controller?.abort())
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

.ps-table__off {
    color: var(--oserp-text-muted);
}
</style>
