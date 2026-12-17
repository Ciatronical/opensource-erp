<!-- src/features/shop/components/ebay-category.field.vue -->
<!--
    eBay-Kategorie wählen: Suche nach Begriff oder Nummer (searchEbayCategories).
    Ohne Eingabe stehen die Kategorien der eigenen Angebote zur Auswahl, beim
    Tippen kommen die Vorschläge von eBay dazu. Der Wert ist die Nummer als
    Text; eine Nummer gilt auch, wenn eBay sie gerade nicht bestätigen kann.

    Verwendet in der Kanalkarte (Standardkategorie) und in der Artikelkarte.
    Beschriftung, Aussehen und Slot append-inner reicht die Ansicht durch.
-->
<template>
    <div @focusin="fokus" @focusout="verlassen">
        <v-autocomplete
            v-bind="$attrs"
            :model-value="wert || null"
            :items="eintraege"
            :loading="laedt"
            :hint="meldung || $attrs.hint"
            :persistent-hint="persistentHint || Boolean(meldung)"
            :no-data-text="t(begriff.length >= 3 ? 'ShopView.ebay.category.noData' : 'ShopView.ebay.category.typeToSearch')"
            no-filter
            clearable
            @update:model-value="waehlen"
            @update:search="tippen"
        >
            <template #item="{ props: eintrag, item }">
                <v-list-item v-bind="eintrag" :subtitle="item.path || undefined" />
            </template>
            <template v-if="$slots['append-inner']" #append-inner>
                <slot name="append-inner" />
            </template>
        </v-autocomplete>
    </div>
</template>

<script>
/** Antworten von eBay, für alle Felder der Sitzung: Kanal | Marktplatz | Begriff => Antwort */
const gemerkt = new Map()
</script>

<script setup>
import { computed, onBeforeUnmount, ref, useAttrs, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useShop } from '../composables/useShop.js'

defineOptions({ inheritAttrs: false })

const props = defineProps({
    modelValue: { type: [String, Number], default: '' },
    channelId: { type: Number, required: true },
    /** Gespeicherte Umgebung und Marktplatz: andere Werte, andere Kategorien */
    market: { type: String, default: '' },
    /** Hinweis (hint) auch ohne Fokus zeigen */
    persistentHint: { type: Boolean, default: false },
})
const emit = defineEmits(['update:modelValue'])

const attrs = useAttrs()
const { t } = useI18n()
const shop = useShop()

const wert = computed(() => String(props.modelValue ?? '').trim())
const antwort = ref(null)
const laedt = ref(false)
const begriff = ref('')
/** Angaben zur gewählten Kategorie, soweit bekannt */
const gewaehlt = ref(null)

const NUMMER = /^\d+$/
const alsEintrag = k => ({ ...k, value: k.id, title: k.name && k.name !== k.id ? `${k.name} (${k.id})` : k.id })

const eintraege = computed(() => {
    const liste = (antwort.value?.results || []).map(alsEintrag)
    const fehlt = id => id && !liste.some(e => e.value === id)
    if (NUMMER.test(begriff.value) && fehlt(begriff.value)) liste.unshift(alsEintrag({ id: begriff.value }))
    // Die gewählte Kategorie muss in der Liste stehen, sonst zeigt das Feld nur
    // die Nummer; beim Suchen steht sie hinter den Treffern
    if (fehlt(wert.value)) {
        const eintrag = alsEintrag(gewaehlt.value?.id === wert.value ? gewaehlt.value : { id: wert.value })
        begriff.value ? liste.push(eintrag) : liste.unshift(eintrag)
    }
    return liste
})

const meldung = computed(() => {
    const a = antwort.value
    if (a?.no_credentials) return t('ShopView.ebay.category.credentials')
    if (a?.error) return a.error
    if (begriff.value && a?.q === begriff.value && !a.results.length) return t('ShopView.ebay.category.noData')
    if (wert.value && gewaehlt.value?.id === wert.value) {
        if (gewaehlt.value.unknown) return t('ShopView.ebay.category.noData')
        if (gewaehlt.value.leaf === false) return t('ShopView.ebay.category.notLeaf')
    }
    return a?.sandbox && begriff.value ? t('ShopView.ebay.category.sandbox') : ''
})

async function abfragen(q) {
    const schluessel = [props.channelId, props.market, q].join('|')
    if (gemerkt.has(schluessel)) return gemerkt.get(schluessel)
    const ergebnis = await shop.searchEbayCategories(props.channelId, q)
    if (!ergebnis) return { results: [], error: shop.error.value }
    // Fehler nicht merken — fehlende Zugangsdaten trägt man gleich nach. Die
    // eigenen Kategorien ändern sich mit jedem Abgleich.
    if (q && !ergebnis.error) gemerkt.set(schluessel, ergebnis)
    return ergebnis
}

let lauf = 0
async function laden(q) {
    const nummer = ++lauf
    laedt.value = true
    const ergebnis = await abfragen(q)
    if (nummer !== lauf) return
    antwort.value = { ...ergebnis, q }
    laedt.value = false
}

// ── Eingabe ──

let imFeld = false
let timer = null
let leeren = null

function fokus() {
    if (imFeld) return
    imFeld = true
    if (!attrs.readonly) laden('')
}

function tippen(text) {
    if (!imFeld) return
    const neu = String(text || '').trim()
    clearTimeout(timer)
    clearTimeout(leeren)
    // Der Titel der gewählten Kategorie ist keine Suche. Beim Verlassen leert
    // das Feld den Text von selbst — eine getippte Nummer soll dann noch gelten.
    if (neu === '' || neu === wert.value || eintraege.value.some(e => e.title === neu && e.value !== neu)) {
        leeren = setTimeout(() => { begriff.value = '' }, 100)
        if (begriff.value) timer = setTimeout(() => laden(''), 350)
        return
    }
    begriff.value = neu
    if (neu.length >= 3) timer = setTimeout(() => laden(neu), 350)
}

function verlassen() {
    imFeld = false
    clearTimeout(timer)
    clearTimeout(leeren)
    // Nummer eingetippt, aber nicht aus der Liste gewählt: sie gilt trotzdem
    if (NUMMER.test(begriff.value) && begriff.value !== wert.value) waehlen(begriff.value)
    begriff.value = ''
}

function waehlen(id) {
    const neu = id ? String(id) : ''
    gewaehlt.value = (antwort.value?.results || []).find(k => k.id === neu) || null
    begriff.value = ''
    if (neu !== wert.value) emit('update:modelValue', neu || null)
}

// Name zur gespeicherten Nummer, auch wenn sie von außen kommt
watch([wert, () => props.market], async ([id, markt], [, vorher]) => {
    if (vorher !== undefined && markt !== vorher) {
        antwort.value = null
        gewaehlt.value = null
    }
    if (!id || (gewaehlt.value?.id === id && gewaehlt.value.name)) return
    if (id.length < 3) return
    const ergebnis = await abfragen(id)
    if (id !== wert.value) return
    const treffer = (ergebnis.results || []).find(k => k.id === id)
    gewaehlt.value = treffer || { id, unknown: !ergebnis.error }
}, { immediate: true })

onBeforeUnmount(() => {
    clearTimeout(timer)
    clearTimeout(leeren)
})
</script>
