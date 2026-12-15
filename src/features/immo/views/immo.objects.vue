<!-- src/features/immo/views/immo.objects.vue -->
<!--
    Grundansicht: alle Häuser, geordnet nach Ort. Oben die Orte als große Knöpfe: wer nach Garzin fährt, tippt „Garzin“ und sieht
    nur die Häuser dort. Je Haus eine Karte mit Foto oder Schemazeichnung, sprechendem Namen (Ort-Straße), Belegung und Monatsmiete.
    Ein Klick lässt das Haus groß werden (Übergang in die Hausansicht).
-->
<template>
    <div class="immo-houses">
        <div v-if="places.length > 1" class="immo-houses__places" role="tablist" :aria-label="t('immo.place.places')">
            <button type="button" class="immo-houses__place" :class="{ 'immo-houses__place--on': !place }" @click="setPlace('')">{{ t('immo.place.all') }} <small>{{ buildings.length }}</small></button>
            <button v-for="p in places" :key="p.name" type="button" class="immo-houses__place" :class="{ 'immo-houses__place--on': place === p.name }" :data-immo-place="p.name" @click="setPlace(p.name)">
                <v-icon icon="mdi-map-marker" size="18" /> {{ p.name }} <small>{{ p.count }}</small>
            </button>
        </div>

        <v-progress-linear v-if="loading && !buildings.length" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>

        <div class="immo-houses__groups">
        <section v-for="g in groups" :key="g.name" class="immo-houses__group">
            <h2 v-if="!place && places.length > 1" class="immo-houses__group-title"><v-icon icon="mdi-map-marker" size="20" /> {{ g.name }}</h2>
            <div class="immo-houses__grid">
                <article v-for="b in g.items" :key="b.id" class="immo-houses__card" tabindex="0" role="link" :aria-label="b.short" :data-immo-house="b.id" @click="open(b)" @keydown.enter="open(b)">
                    <div class="immo-houses__picture" :style="zoom_id === b.id ? { viewTransitionName: 'immo-house' } : null">
                        <img v-if="photos[b.id]" :src="photos[b.id]" :alt="b.short" class="immo-houses__photo">
                        <house-schema v-else :units="b.units" compact />
                    </div>
                    <div class="immo-houses__text">
                        <h3 class="immo-houses__name">{{ b.short }}</h3>
                        <div class="immo-houses__facts">
                            <span v-if="b.unit_count">{{ t('immo.visual.houses.let', { let: b.let_count, total: b.unit_count }) }}</span>
                            <span v-if="b.vacant_count" class="immo-houses__vacant">{{ t('immo.visual.houses.vacant', { n: b.vacant_count }, b.vacant_count) }}</span>
                            <span v-if="b.rent_total" class="immo-houses__rent">{{ t('immo.visual.houses.rent', { amount: formatMoney(b.rent_total) }) }}</span>
                        </div>
                    </div>
                </article>
                <router-link v-if="can_write && g.last" :to="{ name: 'immo-wizard' }" class="immo-houses__card immo-houses__card--add" data-immo-house="new">
                    <v-icon icon="mdi-home-plus-outline" size="44" />
                    <span>{{ t('immo.objects.add_building') }}</span>
                </router-link>
            </div>
        </section>
        </div>

        <div v-if="!loading && !error && !buildings.length" class="immo-houses__empty">
            <v-icon size="64" icon="mdi-home-plus-outline" />
            <p>{{ t('immo.visual.houses.empty') }}</p>
            <v-btn v-if="can_write" color="primary" variant="flat" size="large" prepend-icon="mdi-home-plus-outline" :to="{ name: 'immo-wizard' }">{{ t('immo.objects.add_building') }}</v-btn>
        </div>
    </div>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../stores/immo.store.js'
import { formatMoney } from '../composables/useImmoFormat.js'
import { fetchDocumentBlob } from '../components/documents/documents.lib.js'
import HouseSchema from '../components/visual/house-schema.vue'

const { t } = useI18n()
const router = useRouter()
const store = immoStore()
const buildings = ref(Object.values(store.house_cache))
const photos = reactive({})          // Haus → Bild-URL
const loading = ref(false)
const error = ref(null)
const zoom_id = ref(null)
const place = ref(localStorage.getItem('immo_place') || '')
const can_write = computed(() => store.can('masterdata.write'))

const places = computed(() => {
    const map = new Map()
    for (const b of buildings.value) map.set(b.place || '', (map.get(b.place || '') || 0) + 1)
    return [...map.entries()].map(([name, count]) => ({ name: name || t('immo.place.no_place'), count })).sort((a, b) => a.name.localeCompare(b.name))
})
const groups = computed(() => {
    const shown = places.value.filter(p => !place.value || p.name === place.value)
    const list = (shown.length ? shown : places.value).map(p => ({ name: p.name, items: buildings.value.filter(b => (b.place || t('immo.place.no_place')) === p.name) }))
    if (list.length) list[list.length - 1].last = true
    return list
})
function setPlace(name) {
    place.value = name
    try { name ? localStorage.setItem('immo_place', name) : localStorage.removeItem('immo_place') } catch { /* ignorieren */ }
}

// Das Haus wird groß: die Karte geht fließend in die Hausansicht über (wo der Browser das kann)
async function open(b) {
    const to = { name: 'immo-building', params: { id: String(b.id) } }
    if (!document.startViewTransition || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return router.push(to)
    zoom_id.value = b.id
    await nextTick()
    document.startViewTransition(async () => { await router.push(to); await nextTick() })
}

async function loadPhotos() {
    for (const b of buildings.value) {
        if (!b.photo_document_id || photos[b.id]) continue
        try { photos[b.id] = URL.createObjectURL(await fetchDocumentBlob(b.photo_document_id, 'inline')) } catch { /* ohne Foto bleibt die Schemazeichnung */ }
    }
}
async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('immo_api_visual_portfolio', {})
        buildings.value = res.buildings || []
        store.house_cache = Object.fromEntries(buildings.value.map(b => [b.id, b]))
        if (place.value && !buildings.value.some(b => b.place === place.value)) setPlace('')
        loadPhotos()
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
onMounted(load)
onBeforeUnmount(() => { for (const url of Object.values(photos)) URL.revokeObjectURL(url) })
</script>

<style scoped>
.immo-houses { max-width: 1400px; margin: 0 auto; }
.immo-houses__places { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap-xl); }
.immo-houses__place { display: inline-flex; align-items: center; gap: var(--oserp-gap-xs); min-height: 44px; padding: 0 var(--oserp-gap-lg); border: 2px solid var(--oserp-primary-soft); border-radius: 22px; background: var(--oserp-surface); color: inherit; font: inherit; font-size: 1rem; font-weight: 600; cursor: pointer; }
.immo-houses__place small { font-weight: 400; opacity: 0.7; }
.immo-houses__place:hover, .immo-houses__place:focus-visible { border-color: var(--oserp-primary); outline: none; }
.immo-houses__place--on { background: var(--oserp-primary-soft); border-color: var(--oserp-primary); color: var(--oserp-primary-strong); }
.immo-houses__groups { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xl); align-items: flex-start; }
.immo-houses__group { min-width: 0; }
.immo-houses__group-title { display: flex; align-items: center; gap: var(--oserp-gap-xs); margin: 0 0 var(--oserp-gap); font-size: 1.25rem; font-weight: 700; color: var(--oserp-primary-strong); }
.immo-houses__grid { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-lg); }
.immo-houses__card { flex: 0 1 310px; width: 310px; max-width: 100%; }
.immo-houses__card { display: flex; flex-direction: column; background: var(--oserp-surface); border: 1px solid var(--oserp-border-soft); border-radius: 14px; overflow: hidden; cursor: pointer; transition: box-shadow 0.15s, transform 0.15s; }
.immo-houses__card:hover, .immo-houses__card:focus-visible { box-shadow: 0 6px 20px var(--oserp-border); transform: translateY(-3px); outline: none; }
.immo-houses__picture { position: relative; height: 190px; display: flex; align-items: flex-end; justify-content: center; padding: var(--oserp-gap-lg) var(--oserp-gap-lg) 0; background: var(--oserp-primary-faint); }
.immo-houses__photo { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
.immo-houses__text { padding: var(--oserp-gap-lg); }
.immo-houses__name { margin: 0 0 var(--oserp-gap-sm); font-size: 1.125rem; font-weight: 700; line-height: 1.3; overflow-wrap: anywhere; }
.immo-houses__facts { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); font-size: 0.9375rem; }
.immo-houses__vacant { color: rgb(var(--v-theme-warning)); font-weight: 700; }
.immo-houses__rent { margin-left: auto; font-weight: 600; }
.immo-houses__card--add { align-items: center; justify-content: center; gap: var(--oserp-gap-sm); min-height: 200px; border: 2px dashed var(--oserp-primary-soft); background: transparent; color: var(--oserp-primary) !important; font-weight: 600; text-decoration: none !important; }
.immo-houses__card--add:hover { border-color: var(--oserp-primary); background: var(--oserp-primary-faint); }
.immo-houses__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap); padding: 64px var(--oserp-gap-xl); text-align: center; font-size: 1.0625rem; }
</style>
