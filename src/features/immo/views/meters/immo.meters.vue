<!-- src/features/immo/views/meters/immo.meters.vue -->
<!--
    Zähler: Haus wählen, dann Zählerbaum (Bild), Ablesung erfassen (Tabelle), Ablese-Rundgang (Handy) und Fälligkeiten.
    Route immo-meters, Haus über ?building=, Reiter über ?tab= (tree | readings | round | due).
    Alte Verweise der Fristen (?point=, ?device=) führen direkt in die Messstellen-Akte.
-->
<template>
    <div>
        <page-header :title="t('immo.meters.title')" :subtitle="t('immo.meters.subtitle')" />

        <section-card class="mt__select">
            <div class="mt__controls">
                <v-autocomplete v-model="building_id" :items="buildings" item-title="title" item-value="value" :label="t('immo.meters.building')" :loading="buildings_loading" :no-data-text="t('immo.meters.no_buildings')" class="mt__building" data-test="meters-building" />
                <v-select v-model="year" :items="year_items" :label="t('immo.meters.year')" class="mt__year" @update:model-value="setYear" />
                <v-text-field v-model="from" type="date" :label="t('immo.meters.from')" class="mt__date" />
                <v-text-field v-model="to" type="date" :label="t('immo.meters.to')" class="mt__date" />
            </div>
        </section-card>

        <v-alert v-if="!building_id && !buildings_loading" type="info" variant="tonal" class="mt__gap">{{ t('immo.meters.choose_building') }}</v-alert>
        <template v-else-if="building_id">
            <v-tabs v-model="tab" show-arrows density="comfortable" class="mt__tabs">
                <v-tab class="meters-labelled" value="tree" prepend-icon="mdi-family-tree" data-test="tab-tree">{{ t('immo.meters.tab.tree') }}</v-tab>
                <v-tab class="meters-labelled" value="readings" prepend-icon="mdi-table-edit" data-test="tab-readings">{{ t('immo.meters.tab.readings') }}</v-tab>
                <v-tab class="meters-labelled" value="round" prepend-icon="mdi-walk" data-test="tab-round">{{ t('immo.meters.tab.round') }}</v-tab>
                <v-tab class="meters-labelled" value="due" prepend-icon="mdi-calendar-alert" data-test="tab-due">{{ t('immo.meters.tab.due') }}</v-tab>
            </v-tabs>
            <v-window v-model="tab" :touch="false">
                <v-window-item value="tree">
                    <section-card :title="t('immo.meters.tab.tree')" icon="mdi-family-tree">
                        <p class="mt__help">{{ t('immo.meters.tree.help') }}</p>
                        <immo-meter-tree :building_id="building_id" :period_from="from" :period_to="to" />
                    </section-card>
                </v-window-item>
                <v-window-item value="readings">
                    <section-card :title="t('immo.meters.tab.readings')" icon="mdi-table-edit">
                        <immo-reading-batch v-if="tab === 'readings'" :building_id="building_id" :key_date="to" />
                    </section-card>
                </v-window-item>
                <v-window-item value="round">
                    <immo-reading-rounds v-if="tab === 'round'" :building_id="building_id" :key_date="to" />
                </v-window-item>
                <v-window-item value="due">
                    <section-card :title="t('immo.meters.tab.due')" icon="mdi-calendar-alert">
                        <immo-meter-due v-if="tab === 'due'" :building_id="building_id" :key_date="to" />
                    </section-card>
                </v-window-item>
            </v-window>
        </template>
    </div>
</template>

<script setup>
import '../../components/meters/meters-buttons.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import ImmoMeterTree from '../../components/meters/immo-meter-tree.vue'
import ImmoReadingBatch from '../../components/meters/immo-reading-batch.vue'
import ImmoReadingRounds from '../../components/meters/immo-reading-rounds.vue'
import ImmoMeterDue from '../../components/meters/immo-meter-due.vue'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const store = immoStore()

const STORAGE = 'immo.meters.building'
const TABS = ['tree', 'readings', 'round', 'due']
const this_year = new Date().getFullYear()
const buildings = ref([])
const buildings_loading = ref(false)
const building_id = ref(Number(route.query.building) || Number(localStorage.getItem(STORAGE)) || null)
const year = ref(this_year - 1)
const from = ref(`${this_year - 1}-01-01`)
const to = ref(`${this_year - 1}-12-31`)
const tab = ref(TABS.includes(route.query.tab) ? route.query.tab : 'tree')

const year_items = computed(() => Array.from({ length: 6 }, (_, i) => this_year - i).map(y => ({ value: y, title: String(y) })))
function setYear(y) {
    if (!y) return
    from.value = `${y}-01-01`
    to.value = `${y}-12-31`
}

async function loadBuildings() {
    buildings_loading.value = true
    try {
        const res = await store.immoCall('entityList', { entity: 'buildings_immo', limit: 300, columns: ['name', 'street', 'city'], sort: [{ column: 'name', dir: 'asc' }] })
        buildings.value = (res.rows || []).map(r => ({ value: r.key, title: r.values.name || r.label }))
        if (!building_id.value && buildings.value.length >= 1) building_id.value = buildings.value[0].value
    } catch { buildings.value = [] } finally { buildings_loading.value = false }
}

watch(building_id, v => {
    if (v) localStorage.setItem(STORAGE, String(v))
    if (Number(route.query.building) !== v) router.replace({ query: { ...route.query, building: v ? String(v) : undefined } })
})
watch(tab, v => { if (route.query.tab !== v) router.replace({ query: { ...route.query, tab: v } }) })
watch(() => route.query.tab, v => { if (TABS.includes(v) && v !== tab.value) tab.value = v })
watch([from, to], () => { if (year.value && (from.value !== `${year.value}-01-01` || to.value !== `${year.value}-12-31`)) year.value = null })

onMounted(() => {
    // Verweise der Fristen (Eichfrist …): direkt in die Akte der Messstelle
    if (route.query.point) { router.replace({ name: 'immo-meter-point', params: { id: String(route.query.point) }, query: route.query.device ? { tab: 'devices' } : {} }); return }
    loadBuildings()
})
</script>

<style scoped>
.mt__controls { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); }
.mt__building { flex: 2 1 18rem; }
.mt__year { flex: 1 1 8rem; max-width: 10rem; }
.mt__date { flex: 1 1 10rem; max-width: 12rem; }
.mt__tabs { margin: var(--oserp-gap) 0; }
.mt__gap { margin-top: var(--oserp-gap); }
.mt__help { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); max-width: 50rem; }
</style>
