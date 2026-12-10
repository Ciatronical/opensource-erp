<!-- src/features/immo/views/immo.objects.vue -->
<!--
    Häuser auf einen Blick: je Haus eine Karte mit Foto oder Schemazeichnung (Etagen, Belegung), Adresse, Belegung und Monatsmiete.
    Ein Klick öffnet das Haus. Das Foto lässt sich an der Karte hochladen.
-->
<template>
    <div class="immo-houses">
        <page-header :title="t('immo.visual.houses.title')" :subtitle="t('immo.visual.houses.subtitle')">
            <template #actions>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-home-plus-outline" :to="{ name: 'immo-wizard' }">{{ t('immo.objects.add_building') }}</v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="loading && !buildings.length" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <div v-else-if="!loading && !buildings.length" class="immo-houses__empty">
            <v-icon size="large">mdi-home-plus-outline</v-icon>
            <p>{{ t('immo.visual.houses.empty') }}</p>
        </div>

        <div class="immo-houses__grid">
            <article v-for="b in buildings" :key="b.id" class="immo-houses__card" tabindex="0" role="link" :aria-label="b.name" @click="open(b)" @keydown.enter="open(b)">
                <div class="immo-houses__picture">
                    <img v-if="photos[b.id]" :src="photos[b.id]" :alt="b.name" class="immo-houses__photo">
                    <house-schema v-else :units="b.units" compact />
                    <v-btn
                        v-if="can_write"
                        class="immo-houses__photo-btn"
                        icon="mdi-camera-plus-outline"
                        size="small"
                        variant="tonal"
                        :title="t('immo.visual.houses.photo')"
                        :aria-label="t('immo.visual.houses.photo')"
                        @click.stop="askPhoto(b)"
                    />
                </div>
                <div class="immo-houses__text">
                    <h2 class="immo-houses__name">{{ b.name }}</h2>
                    <p class="immo-houses__address">{{ address(b) }}</p>
                    <div class="immo-houses__facts">
                        <span v-if="b.unit_count"><v-icon size="small">mdi-door</v-icon> {{ t('immo.visual.houses.let', { let: b.let_count, total: b.unit_count }) }}</span>
                        <span v-if="b.vacant_count" class="immo-houses__vacant">{{ t('immo.visual.houses.vacant', { n: b.vacant_count }, b.vacant_count) }}</span>
                        <span v-if="b.rent_total"><v-icon size="small">mdi-cash</v-icon> {{ t('immo.visual.houses.rent', { amount: formatMoney(b.rent_total) }) }}</span>
                    </div>
                </div>
            </article>
        </div>

        <immo-upload-dialog v-model="photo_open" :link="photo_link" preset_type="photo" @uploaded="load" />
    </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import { immoStore } from '../stores/immo.store.js'
import { formatMoney } from '../composables/useImmoFormat.js'
import { fetchDocumentBlob } from '../components/documents/documents.lib.js'
import HouseSchema from '../components/visual/house-schema.vue'
import ImmoUploadDialog from '../components/immo-upload-dialog.vue'

const { t } = useI18n()
const router = useRouter()
const store = immoStore()
const buildings = ref([])
const photos = reactive({})          // Haus → Bild-URL
const photo_ids = {}                 // Haus → geladenes Dokument
const loading = ref(false)
const error = ref(null)
const photo_open = ref(false)
const photo_link = ref(null)
const can_write = computed(() => store.can('masterdata.write'))

const address = (b) => [b.street, [b.zipcode, b.city].filter(Boolean).join(' ')].filter(Boolean).join(', ')
const open = (b) => router.push({ name: 'immo-building', params: { id: String(b.id) } })
function askPhoto(b) { photo_link.value = { entity_type: 'building', entity_id: b.id }; photo_open.value = true }

async function loadPhotos() {
    for (const b of buildings.value) {
        if (!b.photo_document_id || photo_ids[b.id] === b.photo_document_id) continue
        try {
            const blob = await fetchDocumentBlob(b.photo_document_id, 'inline')
            if (photos[b.id]) URL.revokeObjectURL(photos[b.id])
            photos[b.id] = URL.createObjectURL(blob)
            photo_ids[b.id] = b.photo_document_id
        } catch { /* ohne Foto bleibt die Schemazeichnung */ }
    }
}

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('immo_api_visual_portfolio', { owner_id: store.owner_id || undefined })
        buildings.value = res.buildings || []
        loadPhotos()
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
onMounted(load)
watch(() => store.owner_id, load)
onBeforeUnmount(() => { for (const url of Object.values(photos)) URL.revokeObjectURL(url) })
</script>

<style scoped>
.immo-houses__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)); gap: var(--oserp-gap-lg); }
.immo-houses__card { display: flex; flex-direction: column; background: var(--oserp-surface); border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius); overflow: hidden; cursor: pointer; transition: box-shadow 0.15s, transform 0.15s; }
.immo-houses__card:hover, .immo-houses__card:focus-visible { box-shadow: 0 4px 16px var(--oserp-border); transform: translateY(-2px); outline: none; }
.immo-houses__picture { position: relative; height: 190px; display: flex; align-items: flex-end; justify-content: center; padding: var(--oserp-gap-lg) var(--oserp-gap-lg) 0; background: var(--oserp-primary-faint); }
.immo-houses__photo { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
.immo-houses__photo-btn { position: absolute; top: var(--oserp-gap-sm); right: var(--oserp-gap-sm); }
.immo-houses__text { padding: var(--oserp-gap-lg); }
.immo-houses__name { margin: 0; font-size: 1.0625rem; font-weight: 600; line-height: 1.3; }
.immo-houses__address { margin: var(--oserp-gap-xs) 0 var(--oserp-gap); font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-houses__facts { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); font-size: 0.875rem; }
.immo-houses__vacant { color: rgb(var(--v-theme-warning)); font-weight: 600; }
.immo-houses__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
</style>
