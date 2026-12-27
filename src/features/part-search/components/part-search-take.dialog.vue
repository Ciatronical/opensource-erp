<!-- src/features/part-search/components/part-search-take.dialog.vue -->
<!-- Angebot in den Auftrag übernehmen: Menge, Einkaufspreis, Aufschlag, Verkaufspreis -->
<template>
    <v-dialog :model-value="!!offer" max-width="35rem" :persistent="saving" @update:model-value="v => v || emit('close')">
        <v-card v-if="offer">
            <v-card-title>{{ t('PartSearch.takeDialog.title') }}</v-card-title>
            <v-card-subtitle>{{ offer.supplier }}</v-card-subtitle>
            <v-card-text>
                <v-defaults-provider :defaults="fieldDefaults">
                    <form id="ps-take" class="ps-take" @submit.prevent="take">
                        <v-text-field v-model="form.number" :label="t('PartSearch.col.number')" autocomplete="off" />
                        <v-text-field v-model="form.description" :label="t('PartSearch.col.description')" autocomplete="off" />
                        <div class="ps-take__row">
                            <v-text-field v-model="form.qty" :label="t('PartSearch.takeDialog.qty')" inputmode="decimal" autofocus autocomplete="off" @update:model-value="recost" />
                            <v-text-field v-model="form.cost" :label="t('PartSearch.takeDialog.cost')" suffix="€" inputmode="decimal" autocomplete="off" :readonly="offer.ownPart" @update:model-value="editCost" />
                            <v-text-field v-model="form.markup" :label="t('PartSearch.takeDialog.markup')" suffix="%" inputmode="decimal" autocomplete="off" @update:model-value="chooseMarkup" />
                            <v-text-field v-model="form.sellprice" :label="t('PartSearch.takeDialog.sellprice')" suffix="€" inputmode="decimal" autocomplete="off" @update:model-value="editSellprice" />
                        </div>
                        <v-btn v-if="offer.list_price" size="small" variant="text" class="align-self-start" @click="useListPrice">
                            {{ t('PartSearch.takeDialog.useListPrice', { price: formatNumber(offer.list_price, locale) }) }}
                        </v-btn>
                        <v-alert v-if="otherNumber" type="warning" variant="tonal" density="compact">{{ t('PartSearch.takeDialog.otherNumber', { searched }) }}</v-alert>
                        <div v-if="offer.gross" class="ps-take__hint">{{ t('PartSearch.takeDialog.netHint') }}</div>
                        <div v-if="offer.available === false" class="ps-take__hint">{{ t('PartSearch.takeDialog.unavailable') }}</div>
                        <!-- Gleich beim Lieferanten bestellen: Bestellkorb, Mindestbestellwert, Ankunft -->
                        <div v-if="canOrder" class="ps-take__order">
                            <v-checkbox v-model="order" :label="t('PartSearch.takeDialog.order')" hide-details density="compact" />
                            <template v-if="order">
                                <div class="ps-take__hint">{{ t('PartSearch.takeDialog.orderHint') }}</div>
                                <div v-if="info.short" class="ps-take__line ps-take__late">
                                    <v-icon size="small">mdi-package-variant-closed-remove</v-icon>
                                    <span>{{ t('PartSearch.takeDialog.short', { count: formatNumber(info.stock, locale, Number.isInteger(info.stock) ? 0 : 2) }) }}</span>
                                </div>
                                <div v-else-if="arrival" class="ps-take__line" :class="late ? 'ps-take__late' : 'ps-take__ok'">
                                    <v-icon size="small">{{ late ? 'mdi-clock-alert-outline' : 'mdi-truck-check-outline' }}</v-icon>
                                    <span v-if="late">{{ t('PartSearch.takeDialog.arrivalLate', { qty: qtyText, day: dayLabel(arrival, t, locale), needed: dayLabel(needed, t, locale) }) }}</span>
                                    <span v-else>{{ t('PartSearch.takeDialog.arrival', { qty: qtyText, day: dayLabel(arrival, t, locale) }) }}</span>
                                </div>
                                <div v-else class="ps-take__line ps-take__hint">{{ t('PartSearch.takeDialog.arrivalUnknown') }}</div>
                                <!-- Gegen doppeltes Bestellen: dieselbe Nummer liegt schon offen im Korb (nur ein Hinweis) -->
                                <div v-for="line in inBasket" :key="line.id" class="ps-take__line ps-take__late">
                                    <v-icon size="small">mdi-cart-arrow-down</v-icon>
                                    <span>{{ line.text }}</span>
                                </div>
                                <template v-if="stand">
                                    <div class="ps-take__line">
                                        <v-icon size="small">mdi-cart-outline</v-icon>
                                        <span>{{ stand.text }}</span>
                                    </div>
                                    <div v-if="stand.missing > 0" class="ps-take__line ps-take__late">
                                        <v-icon size="small">mdi-alert-outline</v-icon>
                                        <span>{{ t('PartSearch.takeDialog.minMissing', { missing: formatNumber(stand.missing, locale) }) }}</span>
                                    </div>
                                    <div v-else-if="stand.min" class="ps-take__line ps-take__ok">
                                        <v-icon size="small">mdi-check</v-icon>
                                        <span>{{ t('PartSearch.takeDialog.minReached') }}</span>
                                    </div>
                                </template>
                            </template>
                        </div>
                        <v-alert v-if="error" type="warning" variant="tonal" density="compact">{{ error }}</v-alert>
                    </form>
                </v-defaults-provider>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" :disabled="saving" @click="emit('close')">{{ t('PartSearch.recorder.cancel') }}</v-btn>
                <v-btn type="submit" form="ps-take" color="primary" variant="flat" :loading="saving" :disabled="!valid || saving" :title="t('PartSearch.take')" :aria-label="t('PartSearch.take')">{{ t('PartSearch.take') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { formatNumber, parseNumber } from '@/core/utils/numberFormat.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { partSearchCall, partSearchErrorText } from '../composables/usePartSearch.js'
import { basket, offerArrival, normalizeNumber, dayLabel, roundCent, roundFine } from '../composables/usePartSearchBasket.js'

const props = defineProps({
    offer: { type: Object, default: null },
    markup: { type: Number, default: null },
    taxzoneId: { type: [Number, String], default: null },
    transdate: { type: String, default: '' },
    // „Gebraucht bis“ (JJJJ-MM-TT) und die Quelle des Angebots (für den Mindestbestellwert)
    needed: { type: String, default: null },
    // Menge der Suche: damit ist die Menge im Dialog vorbelegt
    qty: { type: Number, default: 1 },
    source: { type: Object, default: null },
    // Das Angebot hat nicht die gesuchte Nummer (Schild „Andere Nummer“ der Trefferliste); searched: die gesuchte Nummer
    otherNumber: { type: Boolean, default: false },
    searched: { type: String, default: '' },
})
const emit = defineEmits(['close', 'taken'])

const { t, locale } = useI18n()
const oserp = oserpStore()
const fieldDefaults = { VTextField: { variant: 'outlined', density: 'compact', hideDetails: 'auto' } }

const form = reactive({ number: '', description: '', qty: '1', cost: '', markup: '', sellprice: '' })
const saving = ref(false)
let chosen = null   // vom Benutzer eingetippter Aufschlag
// Hat der Benutzer Einkaufs- oder Verkaufspreis selbst eingetippt, rechnet eine neue Menge sie nicht mehr um
let costTyped = false
let sellTyped = false
// Einstandspreis mit fünf Stellen, wie das Angebot ihn ergibt (Preis + anteiliger Versand); das Feld zeigt ihn auf Cent. Gerechnet und in den
// Bestellkorb gelegt wird der feine Wert, solange das Feld noch zeigt, was er ergibt; sobald der Benutzer eine andere Zahl tippt, gilt sie.
const costExact = ref(null)
const error = ref('')
const order = ref(true)

const number = text => parseNumber(text, locale.value)
const show = value => (value === null || value === undefined ? '' : formatNumber(value, locale.value))
const round = roundCent
const costValue = () => {
    const typed = number(form.cost)
    return costExact.value !== null && form.cost === show(costExact.value) ? costExact.value : typed
}
const valid = computed(() => String(form.number ?? '').trim() && number(form.qty) > 0 && number(form.sellprice) !== null && number(form.sellprice) >= 0)

// Bestellen geht nur mit Bestellkorb und nie beim eigenen Bestand
const canOrder = computed(() => !!props.offer && !props.offer.ownPart && basket.value !== null)
const qtyValue = computed(() => number(form.qty) || 1)
const qtyText = computed(() => formatNumber(qtyValue.value, locale.value, Number.isInteger(qtyValue.value) ? 0 : 2))
// Ankunft für die eingetragene Menge; short heißt: die bekannte lieferbare Menge ist kleiner als die gewünschte.
// Ohne Tag (arrival null, short false) ist die Ankunft unbekannt.
const info = computed(() => offerArrival(props.offer, qtyValue.value, true))
const arrival = computed(() => info.value.arrival)
const late = computed(() => !!(props.needed && arrival.value && arrival.value > props.needed))

// Dieselbe Teilenummer (ohne Leer- und Sonderzeichen verglichen) schon offen im Bestellkorb
const inBasket = computed(() => {
    const wanted = normalizeNumber(form.number)
    if (!wanted || !canOrder.value) return []
    return (basket.value.suppliers || []).flatMap(supplier => (supplier.lines || [])
        .filter(line => normalizeNumber(line.number) === wanted)
        .map(line => {
            const values = { qty: formatNumber(Number(line.qty) || 0, locale.value, Number.isInteger(Number(line.qty)) ? 0 : 2), number: line.number, supplier: supplier.name, order: line.ordnumber || '' }
            return { id: line.id, text: t(line.ordnumber ? 'PartSearch.takeDialog.inBasketOrder' : 'PartSearch.takeDialog.inBasket', values) }
        }))
})

// Stand des Bestellkorbs bei diesem Lieferanten (nur Quellen mit Nummer; Shops der KI haben keinen Korb)
const stand = computed(() => {
    const id = props.offer?.sourceId
    if (!canOrder.value || !/^\d+$/.test(String(id ?? ''))) return null
    const supplier = (basket.value.suppliers || []).find(s => String(s.source_id) === String(id))
    const total = Number(supplier?.total) || 0
    const withThis = round(total + qtyValue.value * (costValue() || 0))
    const min = Number(props.source?.min_order ?? supplier?.min_order) || null
    const name = supplier?.name || props.source?.name || props.offer.supplier
    const values = { name, total: formatNumber(total, locale.value), with: formatNumber(withThis, locale.value), min: formatNumber(min, locale.value) }
    return { min, missing: min ? round(min - withThis) : 0, text: t(min ? 'PartSearch.takeDialog.basketStateMin' : 'PartSearch.takeDialog.basketState', values) }
})

watch(() => props.offer, offer => {
    if (!offer) return
    error.value = ''
    order.value = oserp.getConfigValue('part_search_order', '1') !== '0'
    chosen = null
    costTyped = sellTyped = false
    Object.assign(form, {
        number: offer.number || '', qty: String(props.qty || 1), cost: setCost(unitCost(offer, props.qty || 1)), sellprice: '',
        description: offer.ownPart ? offer.description : [offer.description || offer.number, offer.brand].filter(Boolean).join(' '),
        markup: props.markup === null ? '' : String(props.markup).replace('.', ','),
    })
    if (offer.ownPart) { form.sellprice = show(offer.sellprice); fromSellprice() } else fromMarkup()
}, { immediate: true })

/** Einstandspreis je Stück: Preis plus anteiliger Versand (der Versand gilt je Bestellung, nicht je Stück) */
function unitCost(offer, count) {
    if (offer.price === null) return null
    return roundFine(offer.price + (offer.shipping || 0) / Math.max(1, Number(count) || 1))
}

/** Setzt den Einstandspreis im Feld (auf Cent angezeigt) und merkt sich den feinen Wert; liefert den Text fürs Feld */
function setCost(value) {
    costExact.value = value
    return show(value)
}

/** Neue Menge: den Einstandspreis neu rechnen, außer der Benutzer hat ihn selbst überschrieben */
function recost() {
    if (props.offer.ownPart || costTyped) return
    form.cost = setCost(unitCost(props.offer, number(form.qty)))
    if (sellTyped) fromSellprice()
    else fromMarkup()
}

function editCost() {
    costTyped = true
    costExact.value = null
    // Ein von Hand getippter Verkaufspreis bleibt stehen; der Aufschlag folgt ihm
    if (sellTyped) fromSellprice()
    else fromMarkup()
}

function editSellprice() {
    // Leert der Benutzer das Feld, rechnet der Aufschlag den Verkaufspreis wieder
    sellTyped = String(form.sellprice ?? '').trim() !== ''
    fromSellprice()
}

function fromMarkup() {
    const cost = number(form.cost)
    const markup = number(form.markup)
    if (cost !== null && markup !== null) form.sellprice = show(round(cost * (1 + markup / 100)))
}

function chooseMarkup() {
    chosen = number(form.markup)
    // Ändert der Benutzer den Aufschlag, gilt wieder der Verkaufspreis aus Einstandspreis und Aufschlag
    sellTyped = false
    fromMarkup()
}

function fromSellprice() {
    const cost = number(form.cost)
    const sellprice = number(form.sellprice)
    if (cost > 0 && sellprice !== null) form.markup = String(Math.round((sellprice / cost - 1) * 1000) / 10).replace('.', locale.value === 'en' ? '.' : ',')
}

function useListPrice() {
    form.sellprice = show(props.offer.list_price)
    editSellprice()
}

async function take() {
    if (!valid.value || saving.value) return
    saving.value = true
    error.value = ''
    try {
        const { article } = await partSearchCall('takePartSearchOffer', {
            number: form.number, description: form.description, qty: number(form.qty), sellprice: number(form.sellprice),
            // Eigenes Teil: der hinterlegte Einkaufspreis bleibt, wie er ist
            cost: props.offer.ownPart ? 0 : (number(form.cost) || 0),
            vendor_id: props.offer.vendor_id, taxzone_id: Number(props.taxzoneId) || 0, transdate: props.transdate || '',
        })
        const ordering = canOrder.value && order.value
        if (canOrder.value) oserp.setConfigValue('part_search_order', order.value ? '1' : '0')
        // Nur ein bewusst gewählter Aufschlag gilt als Vorschlag für das nächste Teil
        emit('taken', {
            article, markup: props.offer.ownPart ? null : chosen, order: ordering,
            form: { number: form.number, description: form.description, qty: number(form.qty), cost: costValue() },
        })
    } catch (e) {
        error.value = partSearchErrorText(e, t)
    } finally {
        saving.value = false
    }
}
</script>

<style scoped>
.ps-take {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
}

.ps-take__row {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(7rem, 1fr));
    gap: var(--oserp-gap);
}

.ps-take__order {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-primary-faint);
}

.ps-take__line {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
}

.ps-take__ok {
    color: rgb(var(--v-theme-success));
}

.ps-take__late {
    color: rgb(var(--v-theme-warning));
    font-weight: var(--oserp-section-title-weight);
}

.ps-take__hint {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}
</style>
