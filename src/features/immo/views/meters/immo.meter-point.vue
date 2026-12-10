<!-- src/features/immo/views/meters/immo.meter-point.vue -->
<!--
    Messstellen-Akte: Übersicht (Verbrauch je Jahr mit Vorjahresvergleich, Verlauf), Geräte mit Registern und Eichfrist,
    Ablesungen als Tabelle und Kurve, Plausibilitätsbefunde, Belege (A18) und Liefervertrag/Tarif.
    Route immo-meter-point (/:id), Reiter über ?tab=
-->
<template>
    <div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="not_found" type="warning" variant="tonal">{{ t('immo.meters.point.not_found') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="point">
            <page-header :title="point.name" :subtitle="subtitle" :back-to="back_to">
                <v-chip size="small" variant="tonal">{{ point.point_kind_code === 'virtual' ? t('immo.meters.node.virtual') : catLabel('media_immo', point.medium_code, point.medium_code) }}</v-chip>
                <v-chip v-if="point.valid_to" size="small" variant="tonal" color="warning">{{ t('immo.object.ended', { date: formatDate(point.valid_to) }) }}</v-chip>
                <template #actions>
                    <v-btn class="meters-labelled" v-if="store.can('reading.write') && point.point_kind_code !== 'virtual'" color="primary" variant="flat" size="small" prepend-icon="mdi-pencil-plus-outline" @click="read_open = true">{{ t('immo.meters.node.read') }}</v-btn>
                    <v-btn class="meters-labelled" v-if="store.can('meter.write')" variant="tonal" size="small" prepend-icon="mdi-pencil-outline" @click="edit_open = true">{{ t('immo.meters.node.edit') }}</v-btn>
                </template>
            </page-header>

            <v-tabs v-model="tab" show-arrows density="comfortable" class="mp__tabs">
                <v-tab v-for="x in tabs" class="meters-labelled" :key="x.key" :value="x.key" :prepend-icon="x.icon">{{ x.title }}</v-tab>
            </v-tabs>
            <v-window v-model="tab" class="mp__window" :touch="false">
                <v-window-item value="overview">
                    <section-card :title="t('immo.meters.point.consumption')" icon="mdi-chart-bar">
                        <immo-meter-consumption :point_id="id" :unit="unit_symbol" :key="'c' + refresh" />
                    </section-card>
                    <section-card v-if="point.point_kind_code !== 'virtual'" :title="t('immo.meters.point.course')" icon="mdi-chart-line" class="mp__gap">
                        <immo-meter-readings-compact :point_id="id" :unit="unit_symbol" :key="'r' + refresh" />
                    </section-card>
                    <section-card :title="t('immo.meters.point.master')" icon="mdi-information-outline" class="mp__gap">
                        <dl class="mp__facts">
                            <template v-for="f in facts" :key="f.label"><dt>{{ f.label }}</dt><dd>{{ f.value }}</dd></template>
                        </dl>
                        <v-alert v-if="point.point_kind_code === 'virtual'" type="info" variant="tonal" density="compact" class="mt-2">{{ t('immo.meters.point.virtual_hint') }}</v-alert>
                    </section-card>
                </v-window-item>
                <v-window-item value="devices">
                    <section-card :title="t('immo.meters.point.devices')" icon="mdi-gauge">
                        <immo-meter-devices :point="point" :building_id="building_id" @changed="onDevices" />
                        <p class="mp__legal"><v-icon icon="mdi-scale-balance" size="x-small" /> {{ t('immo.meters.point.legal_calibration') }}</p>
                    </section-card>
                </v-window-item>
                <v-window-item value="readings">
                    <section-card :title="t('immo.meters.point.readings')" icon="mdi-format-list-numbered">
                        <immo-meter-readings :point="point" :registers="registers" :key="'rd' + refresh" @changed="refresh_findings++" />
                    </section-card>
                </v-window-item>
                <v-window-item value="findings">
                    <section-card :title="t('immo.meters.point.findings')" icon="mdi-shield-search">
                        <template #actions>
                            <v-btn class="meters-labelled" size="small" variant="tonal" prepend-icon="mdi-shield-check-outline" :loading="checking" @click="runChecks">{{ t('immo.meters.point.run_checks') }}</v-btn>
                        </template>
                        <p class="mp__help">{{ t('immo.meters.point.findings_help') }}</p>
                        <immo-compliance-panel :key="'f' + refresh_findings" entity_type="meter_point" :entity_id="Number(id)" />
                        <template v-for="d in devices" :key="'fd' + d.id + ':' + refresh_findings">
                            <h3 class="mp__h3">{{ t('immo.meters.point.device_findings', { no: d.serial_no || '#' + d.id }) }}</h3>
                            <immo-compliance-panel entity_type="meter_device" :entity_id="Number(d.id)" />
                        </template>
                    </section-card>
                </v-window-item>
                <v-window-item value="docs">
                    <section-card :title="t('immo.meters.point.docs')" icon="mdi-paperclip">
                        <immo-meter-documents :point_id="id" :devices="devices" />
                    </section-card>
                </v-window-item>
                <v-window-item value="tariff">
                    <section-card :title="t('immo.meters.point.tariff')" icon="mdi-file-sign">
                        <immo-meter-tariff :point_id="id" :building_id="building_id" />
                    </section-card>
                </v-window-item>
            </v-window>

            <immo-entity-dialog v-model="edit_open" entity="meter_points_immo" :id="id" @saved="load" />
            <immo-reading-dialog v-model="read_open" :point="point" @saved="refresh++" />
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
import { formatDate } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoEntityDialog from '../../components/immo-entity-dialog.vue'
import ImmoCompliancePanel from '../../components/compliance/immo-compliance-panel.vue'
import ImmoMeterConsumption from '../../components/meters/immo-meter-consumption.vue'
import ImmoMeterReadings from '../../components/meters/immo-meter-readings.vue'
import ImmoMeterReadingsCompact from '../../components/meters/immo-meter-readings-compact.vue'
import ImmoMeterDevices from '../../components/meters/immo-meter-devices.vue'
import ImmoMeterDocuments from '../../components/meters/immo-meter-documents.vue'
import ImmoMeterTariff from '../../components/meters/immo-meter-tariff.vue'
import ImmoReadingDialog from '../../components/meters/immo-reading-dialog.vue'
import { unitSymbol } from '../../components/meters/useMeters.js'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const store = immoStore()

const id = computed(() => String(route.params.id))
const point = ref(null)
const unit_name = ref('')
const building_id = ref(null)
const loading = ref(false)
const error = ref(null)
const not_found = ref(false)
const devices = ref([])
const registers = ref([])
const refresh = ref(0)
const refresh_findings = ref(0)
const checking = ref(false)
const edit_open = ref(false)
const read_open = ref(false)
const tab = ref(String(route.query.tab || 'overview'))

const tabs = computed(() => [
    { key: 'overview', title: t('immo.meters.point.tab.overview'), icon: 'mdi-view-dashboard-outline' },
    { key: 'devices', title: t('immo.meters.point.tab.devices'), icon: 'mdi-gauge' },
    { key: 'readings', title: t('immo.meters.point.tab.readings'), icon: 'mdi-format-list-numbered' },
    { key: 'findings', title: t('immo.meters.point.tab.findings'), icon: 'mdi-shield-search' },
    { key: 'docs', title: t('immo.meters.point.tab.docs'), icon: 'mdi-paperclip' },
    { key: 'tariff', title: t('immo.meters.point.tab.tariff'), icon: 'mdi-file-sign' },
])
const unit_symbol = computed(() => unitSymbol(point.value?.unit_code))
const subtitle = computed(() => [unit_name.value, point.value?.location_text].filter(Boolean).join(' · '))
const back_to = computed(() => ({ name: 'immo-meters', query: building_id.value ? { building: String(building_id.value) } : {} }))
const facts = computed(() => {
    const p = point.value
    if (!p) return []
    const rows = [
        [t('immo.meters.point.f.code'), p.code], [t('immo.meters.point.f.class'), p.meter_class_code ? catLabel('meter_classes_immo', p.meter_class_code, p.meter_class_code) : ''],
        [t('immo.meters.point.f.mode'), p.measure_mode_code ? catLabel('measure_modes_immo', p.measure_mode_code, p.measure_mode_code) : ''],
        [t('immo.meters.point.f.unit'), unitSymbol(p.unit_code)], [t('immo.meters.point.f.supply'), p.supply_party_code ? catLabel('supply_parties_immo', p.supply_party_code, p.supply_party_code) : ''],
        [t('immo.meters.point.f.malo'), p.malo_id], [t('immo.meters.point.f.melo'), p.melo_id],
        [t('immo.meters.point.f.valid'), formatDate(p.valid_from) + (p.valid_to ? ' – ' + formatDate(p.valid_to) : '')],
    ]
    return rows.filter(([, v]) => v).map(([label, value]) => ({ label, value }))
})

function onDevices(d) { devices.value = d.devices; registers.value = d.registers }

async function load() {
    loading.value = !point.value; error.value = null; not_found.value = false
    try {
        const rec = await store.immoCall('entityGet', { entity: 'meter_points_immo', id: Number(id.value) })
        point.value = { id: Number(id.value), ...rec.values }
        building_id.value = rec.values.building_id || null
        unit_name.value = rec.labels?.unit_id || ''
        if (!building_id.value && rec.values.unit_id) {
            const u = await store.immoCall('entityGet', { entity: 'units_immo', id: rec.values.unit_id }).catch(() => null)
            building_id.value = u?.values?.building_id || null
        }
        refresh.value++
    } catch (e) {
        if (e.code === 'IMMO_NOT_FOUND') not_found.value = true
        else error.value = e
        point.value = null
    } finally {
        loading.value = false
    }
}

async function runChecks() {
    checking.value = true
    try {
        await store.immoCall('runPlausibility', { scope: 'point', id: Number(id.value) })
        for (const d of devices.value) await store.immoCall('runPlausibility', { scope: 'device', id: Number(d.id) }).catch(() => null)
        refresh_findings.value++
    } catch (e) {
        store.showError(e)
    } finally {
        checking.value = false
    }
}

watch(tab, v => { if (route.query.tab !== v) router.replace({ query: { ...route.query, tab: v } }) })
watch(() => route.query.tab, v => { if (v && v !== tab.value) tab.value = String(v) })
watch(id, load)
onMounted(load)
</script>

<style scoped>
.mp__tabs { margin-bottom: var(--oserp-gap); }
.mp__gap { margin-top: var(--oserp-gap); }
.mp__facts { display: grid; grid-template-columns: auto 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0; }
.mp__facts dt { color: var(--oserp-text-muted); }
.mp__facts dd { margin: 0; overflow-wrap: anywhere; }
.mp__legal { color: var(--oserp-text-muted); font-size: 0.85rem; margin-top: var(--oserp-gap); }
.mp__help { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
.mp__h3 { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); margin: var(--oserp-gap-lg) 0 var(--oserp-gap-sm); }
</style>
