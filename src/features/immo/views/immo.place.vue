<!-- src/features/immo/views/immo.place.vue -->
<!--
    Ein Haus, groß: links das Haus im Schnitt (Etagen, Wohnungen mit Bewohnern, Nebenflächen), rechts das, was gerade gewählt ist –
    ohne Auswahl die Sachen des ganzen Hauses (Zähler, Mülltonnen für alle, Abrechnung), nach einem Klick auf eine Wohnung diese Wohnung
    mit Bewohnern, Zählern, Mülltonnen und Schlüsseln. Man sieht nie etwas von einem anderen Haus.
    Routen: immo-building (/:id = Haus) und immo-unit (/:id = Wohnung; das Haus wird dazu geladen).
-->
<template>
    <div class="hv">
        <nav class="hv__crumbs" :aria-label="t('immo.place.path')">
            <router-link :to="{ name: 'immo' }"><v-icon icon="mdi-home-city-outline" size="18" /> {{ t('immo.shell.houses') }}</router-link>
            <template v-if="building">
                <v-icon icon="mdi-chevron-right" size="18" />
                <a v-if="building.place" href="#" @click.prevent="toPlace">{{ building.place }}</a>
                <v-icon v-if="building.place" icon="mdi-chevron-right" size="18" />
                <router-link v-if="unit_id" :to="{ name: 'immo-building', params: { id: String(building.id) } }">{{ building.short }}</router-link>
                <strong v-else>{{ building.short }}</strong>
                <template v-if="selected"><v-icon icon="mdi-chevron-right" size="18" /><strong>{{ selected.part || selected.name }}</strong></template>
            </template>
        </nav>

        <v-progress-linear v-if="loading && !building" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>

        <template v-if="building">
            <header class="hv__head">
                <div class="hv__head-text">
                    <h1 class="hv__title">{{ building.short }}</h1>
                    <p class="hv__sub">
                        <span>{{ address }}</span>
                        <span v-if="main_count">{{ t('immo.visual.houses.let', { let: let_count, total: main_count }) }}</span>
                        <span v-if="vacant_count" class="hv__vacant">{{ t('immo.visual.houses.vacant', { n: vacant_count }, vacant_count) }}</span>
                        <span v-if="rent_total">{{ t('immo.visual.houses.rent', { amount: formatMoney(rent_total) }) }}</span>
                    </p>
                </div>
                <div class="hv__head-actions">
                    <v-btn v-if="has_meters" color="primary" variant="flat" size="large" prepend-icon="mdi-walk" :to="{ name: 'immo-meters', query: { building: String(building.id), tab: 'round' } }">{{ t('immo.place.round') }}</v-btn>
                    <v-menu location="bottom end">
                        <template #activator="{ props: p }"><v-btn v-bind="p" icon="mdi-dots-vertical" variant="tonal" color="primary" :title="t('immo.shell.more')" :aria-label="t('immo.shell.more')" /></template>
                        <v-list density="comfortable">
                            <v-list-item v-if="can_write" prepend-icon="mdi-door-open" :title="t('immo.place.unit_add')" @click="unit_open = true" />
                            <v-list-item v-if="can_write" prepend-icon="mdi-floor-plan" :title="t('immo.place.arrange')" :to="{ name: 'immo-wizard', query: { building: String(building.id) } }" />
                            <v-list-item v-if="can_write" prepend-icon="mdi-camera-plus-outline" :title="t('immo.visual.houses.photo')" @click="photo_open = true" />
                            <v-list-item v-if="can_write" prepend-icon="mdi-pencil-outline" :title="t('immo.place.house_edit')" @click="edit_open = true" />
                            <v-list-item prepend-icon="mdi-file-sign" :title="t('immo.place.house_contracts')" :to="{ name: 'immo-contracts', query: { building: String(building.id) } }" />
                            <v-list-item prepend-icon="mdi-folder-open-outline" :title="t('immo.place.all_details')" :to="{ name: 'immo-record', params: { entity: 'buildings_immo', id: String(building.id) } }" />
                        </v-list>
                    </v-menu>
                </div>
            </header>

            <div class="hv__split" :class="{ 'hv__split--unit': !!unit_id }">
                <div class="hv__stage" style="view-transition-name: immo-house">
                    <house-schema :units="units" :selected="unit_id" @select="pick" />
                    <p v-if="!units.length" class="hv__empty">{{ t('immo.place.no_units') }}</p>
                    <ul class="hv__legend" aria-hidden="true">
                        <li><i class="hv__dot hv__dot--let" /> {{ t('immo.visual.status.let') }}</li>
                        <li><i class="hv__dot hv__dot--vacant" /> {{ t('immo.visual.status.vacant') }}</li>
                        <li><i class="hv__dot hv__dot--other" /> {{ t('immo.visual.status.other') }}</li>
                    </ul>
                </div>
                <aside ref="panel" class="hv__panel">
                    <place-unit v-if="unit_id" :key="unit_id" :unit_id="unit_id" @changed="load" @close="pick(null)" />
                    <v-progress-linear v-else-if="!data" indeterminate />
                    <place-house v-else :building="building" :meters="data?.common_meters || []" :bins="data?.common_bins || []" @changed="load" />
                </aside>
            </div>
        </template>

        <immo-entity-dialog v-if="building" v-model="edit_open" entity="buildings_immo" :id="building.id" @saved="load" />
        <immo-entity-dialog v-if="building" v-model="unit_open" entity="units_immo" :defaults="{ building_id: building.id, valid_from: today }" :hide="['plot_id', 'parent_unit_id', 'unit_no']" @saved="load" />
        <immo-upload-dialog v-if="building" v-model="photo_open" :link="{ entity_type: 'building', entity_id: building.id }" preset_type="photo" @uploaded="load" />
    </div>
</template>

<script setup>
import { computed, nextTick, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../stores/immo.store.js'
import { formatMoney } from '../composables/useImmoFormat.js'
import HouseSchema from '../components/visual/house-schema.vue'
import PlaceUnit from '../components/place/place-unit.vue'
import PlaceHouse from '../components/place/place-house.vue'
import ImmoEntityDialog from '../components/immo-entity-dialog.vue'
import ImmoUploadDialog from '../components/immo-upload-dialog.vue'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const display = useDisplay()
const store = immoStore()

const data = ref(null)
const loading = ref(false)
const error = ref(null)
const panel = ref(null)
const edit_open = ref(false)
const unit_open = ref(false)
const photo_open = ref(false)
const today = new Date().toISOString().slice(0, 10)

const is_unit_route = computed(() => route.meta.immo_level === 'unit')
const unit_id = computed(() => (is_unit_route.value ? Number(route.params.id) : null))
// Solange die Abfrage läuft, zeigt die Karte aus der Grundansicht das Haus schon groß
const cached = computed(() => (is_unit_route.value ? null : store.house_cache[Number(route.params.id)] || null))
const building = computed(() => data.value?.building || cached.value)
const units = computed(() => data.value?.units || cached.value?.units || [])
const selected = computed(() => units.value.find(u => u.id === unit_id.value) || null)
const main = computed(() => units.value.filter(u => !u.is_ancillary))
const main_count = computed(() => main.value.length)
const let_count = computed(() => main.value.filter(u => u.status === 'let').length)
const vacant_count = computed(() => main.value.filter(u => u.status === 'vacant').length)
const rent_total = computed(() => units.value.reduce((s, u) => s + (Number(u.rent_total) || 0), 0))
const has_meters = computed(() => (data.value?.common_meters?.length || 0) + units.value.reduce((n, u) => n + (u.meter_count || 0), 0) > 0)
const address = computed(() => { const b = building.value || {}; return [b.street, [b.zipcode, b.city].filter(Boolean).join(' ')].filter(Boolean).join(', ') })
const can_write = computed(() => store.can('masterdata.write'))

function pick(u) {
    if (!u) return router.push({ name: 'immo-building', params: { id: String(building.value.id) } })
    if (u.id === unit_id.value) return
    router.push({ name: 'immo-unit', params: { id: String(u.id) } })
}
function toPlace() {
    try { localStorage.setItem('immo_place', building.value.place) } catch { /* ignorieren */ }
    router.push({ name: 'immo' })
}

async function load() {
    loading.value = true
    error.value = null
    try {
        data.value = await store.immoCall('immo_api_visual_building', is_unit_route.value ? { unit_id: Number(route.params.id) } : { building_id: Number(route.params.id) })
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
// Wechsel zwischen Wohnungen desselben Hauses lädt das Haus nicht neu; auf dem Handy rückt die gewählte Wohnung ins Bild
watch(() => [route.name, route.params.id], async () => {
    if (!['immo-building', 'immo-unit'].includes(route.name)) return
    const same_house = data.value && (is_unit_route.value ? units.value.some(u => u.id === Number(route.params.id)) : data.value.building.id === Number(route.params.id))
    if (!same_house) { data.value = null; await load() }
    if (unit_id.value && display.smAndDown.value) { await nextTick(); panel.value?.scrollIntoView({ behavior: 'smooth', block: 'start' }) }
}, { immediate: true })
</script>

<style scoped>
.hv { max-width: 1400px; margin: 0 auto; }
.hv__crumbs { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); min-height: 32px; margin-bottom: var(--oserp-gap-sm); font-size: 0.9375rem; }
.hv__crumbs a { display: inline-flex; align-items: center; gap: 4px; font-weight: 600; }
.hv__head { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap) var(--oserp-gap-lg); margin-bottom: var(--oserp-gap-lg); }
.hv__head-text { flex: 1 1 320px; min-width: 0; }
.hv__title { margin: 0; font-size: 2rem; font-weight: 800; line-height: 1.15; overflow-wrap: anywhere; }
.hv__sub { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: var(--oserp-gap-xs) 0 0; font-size: 1rem; }
.hv__vacant { color: rgb(var(--v-theme-warning)); font-weight: 700; }
.hv__head-actions { display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.hv__head-actions :deep(.v-btn--size-large) { text-transform: none; }
.hv__split { display: grid; grid-template-columns: minmax(0, 1.15fr) minmax(0, 1fr); gap: var(--oserp-gap-xl); align-items: start; }
.hv__stage { position: sticky; top: var(--oserp-gap); padding: var(--oserp-gap-xl) var(--oserp-gap-lg) var(--oserp-gap-lg) 72px; border-radius: 18px; background: var(--oserp-primary-faint); }
.hv__legend { display: flex; flex-wrap: wrap; justify-content: center; gap: var(--oserp-gap-lg); list-style: none; margin: var(--oserp-gap-lg) 0 0; padding: 0; font-size: 0.875rem; }
.hv__legend li { display: flex; align-items: center; gap: var(--oserp-gap-xs); }
.hv__dot { width: 16px; height: 16px; border-radius: 4px; border: 1px solid var(--oserp-border); }
.hv__dot--let { background: var(--oserp-primary-soft); border-color: color-mix(in srgb, var(--oserp-primary) 40%, transparent); }
.hv__dot--vacant { background: color-mix(in srgb, rgb(var(--v-theme-warning)) 14%, var(--oserp-surface)); border: 1px dashed rgb(var(--v-theme-warning)); }
.hv__dot--other { background: var(--oserp-surface-soft); }
.hv__empty { text-align: center; margin: var(--oserp-gap-lg) 0 0; }
.hv__panel { min-width: 0; scroll-margin-top: var(--oserp-gap); }
@media (max-width: 960px) {
    .hv__split { grid-template-columns: minmax(0, 1fr); }
    .hv__stage { position: static; padding: var(--oserp-gap-lg) var(--oserp-gap); }
    .hv__title { font-size: 1.5rem; }
}
</style>
