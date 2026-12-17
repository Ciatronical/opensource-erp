<!-- src/features/part-search/components/part-search-take.dialog.vue -->
<!-- Angebot in den Auftrag übernehmen: Menge, Einkaufspreis, Aufschlag, Verkaufspreis -->
<template>
    <v-dialog :model-value="!!offer" max-width="560" @update:model-value="v => v || emit('close')">
        <v-card v-if="offer">
            <v-card-title>{{ t('PartSearch.takeDialog.title') }}</v-card-title>
            <v-card-subtitle>{{ offer.supplier }}</v-card-subtitle>
            <v-card-text>
                <v-defaults-provider :defaults="fieldDefaults">
                    <form id="ps-take" class="ps-take" @submit.prevent="take">
                        <v-text-field v-model="form.number" :label="t('PartSearch.col.number')" autocomplete="off" />
                        <v-text-field v-model="form.description" :label="t('PartSearch.col.description')" autocomplete="off" />
                        <div class="ps-take__row">
                            <v-text-field v-model="form.qty" :label="t('PartSearch.takeDialog.qty')" inputmode="decimal" autofocus autocomplete="off" />
                            <v-text-field v-model="form.cost" :label="t('PartSearch.takeDialog.cost')" suffix="€" inputmode="decimal" autocomplete="off" :readonly="offer.ownPart" @update:model-value="fromMarkup" />
                            <v-text-field v-model="form.markup" :label="t('PartSearch.takeDialog.markup')" suffix="%" inputmode="decimal" autocomplete="off" @update:model-value="chooseMarkup" />
                            <v-text-field v-model="form.sellprice" :label="t('PartSearch.takeDialog.sellprice')" suffix="€" inputmode="decimal" autocomplete="off" @update:model-value="fromSellprice" />
                        </div>
                        <v-btn v-if="offer.list_price" size="small" variant="text" class="align-self-start" @click="useListPrice">
                            {{ t('PartSearch.takeDialog.useListPrice', { price: formatNumber(offer.list_price, locale) }) }}
                        </v-btn>
                        <div v-if="offer.gross" class="ps-take__hint">{{ t('PartSearch.takeDialog.netHint') }}</div>
                        <div v-if="offer.available === false" class="ps-take__hint">{{ t('PartSearch.takeDialog.unavailable') }}</div>
                        <v-alert v-if="error" type="warning" variant="tonal" density="compact">{{ error }}</v-alert>
                    </form>
                </v-defaults-provider>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="emit('close')">{{ t('PartSearch.recorder.cancel') }}</v-btn>
                <v-btn type="submit" form="ps-take" color="primary" variant="flat" :loading="saving" :disabled="!valid">{{ t('PartSearch.take') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { formatNumber, parseNumber } from '@/core/utils/numberFormat.js'
import { partSearchCall } from '../composables/usePartSearch.js'

const props = defineProps({
    offer: { type: Object, default: null },
    markup: { type: Number, default: null },
    taxzoneId: { type: [Number, String], default: null },
    transdate: { type: String, default: '' },
})
const emit = defineEmits(['close', 'taken'])

const { t, locale } = useI18n()
const fieldDefaults = { VTextField: { variant: 'outlined', density: 'compact', hideDetails: 'auto' } }

const form = reactive({ number: '', description: '', qty: '1', cost: '', markup: '', sellprice: '' })
const saving = ref(false)
let chosen = null   // vom Benutzer eingetippter Aufschlag
const error = ref('')

const number = text => parseNumber(text, locale.value)
const show = value => (value === null || value === undefined ? '' : formatNumber(value, locale.value))
const round = value => Math.round(value * 100) / 100
const valid = computed(() => form.number.trim() && number(form.qty) > 0 && number(form.sellprice) !== null && number(form.sellprice) >= 0)

watch(() => props.offer, offer => {
    if (!offer) return
    error.value = ''
    chosen = null
    // Versand gehört zu den Kosten des Teils
    const cost = offer.price === null ? null : round(offer.price + (offer.shipping || 0))
    Object.assign(form, {
        number: offer.number || '', qty: '1', cost: show(cost), sellprice: '',
        description: offer.ownPart ? offer.description : [offer.description || offer.number, offer.brand].filter(Boolean).join(' '),
        markup: props.markup === null ? '' : String(props.markup).replace('.', ','),
    })
    if (offer.ownPart) { form.sellprice = show(offer.sellprice); fromSellprice() } else fromMarkup()
}, { immediate: true })

function fromMarkup() {
    const cost = number(form.cost)
    const markup = number(form.markup)
    if (cost !== null && markup !== null) form.sellprice = show(round(cost * (1 + markup / 100)))
}

function chooseMarkup() {
    chosen = number(form.markup)
    fromMarkup()
}

function fromSellprice() {
    const cost = number(form.cost)
    const sellprice = number(form.sellprice)
    if (cost > 0 && sellprice !== null) form.markup = String(Math.round((sellprice / cost - 1) * 1000) / 10).replace('.', locale.value === 'en' ? '.' : ',')
}

function useListPrice() {
    form.sellprice = show(props.offer.list_price)
    fromSellprice()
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
        // Nur ein bewusst gewählter Aufschlag gilt als Vorschlag für das nächste Teil
        emit('taken', { article, markup: props.offer.ownPart ? null : chosen })
    } catch (e) {
        error.value = e.message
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
    grid-template-columns: repeat(auto-fit, minmax(110px, 1fr));
    gap: var(--oserp-gap);
}

.ps-take__hint {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}
</style>
