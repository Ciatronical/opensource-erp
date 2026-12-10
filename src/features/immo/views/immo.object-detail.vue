<!-- src/features/immo/views/immo.object-detail.vue -->
<!--
    Detailseite einer Ebene des Objekt-Baums (Eigentümer, Grundstück, Haus, Einheit) mit fester
    Anordnung: Kopf mit Adresse und Status, Reiter Einheiten, Verträge, Zähler, Kosten, Vorgänge,
    dazu Felder, weitere Unterlisten und die Reiter Dokumente, Notizen, Fristen u. a.
    Die Ebene steht in route.meta.immo_level.
-->
<template>
    <immo-entity-detail
        :key="level + ':' + route.params.id"
        :entity="def.entity"
        :id="String(route.params.id)"
        :featured="featured"
        :extra_tabs="extra_tabs"
        :back_to="{ name: 'immo-objects' }"
        @deleted="router.push({ name: 'immo-objects' })"
    >
        <template #header-extra="{ record }">
            <v-chip v-if="record.values.valid_to" size="small" color="warning" variant="tonal">{{ t('immo.object.ended', { date: formatDate(record.values.valid_to) }) }}</v-chip>
            <v-chip v-else size="small" color="success" variant="tonal">{{ t('immo.object.active') }}</v-chip>
        </template>
        <template #tab-contracts>
            <immo-contracts embedded :scope="scope" />
        </template>
        <template #tab-meters>
            <immo-building-meters v-if="level === 'building'" :building_id="Number(route.params.id)" />
            <object-meters v-else :scope="scope" />
        </template>
        <template #tab-settlements>
            <object-settlements :building_id="Number(route.params.id)" />
        </template>
        <template #tab-tariff>
            <object-tariff :scope="scope" />
        </template>
        <template #tab-result>
            <object-result :scope="scope" />
        </template>
        <template #summary="{ record }">
            <immo-xlinks :kind="level" :entity_id="route.params.id" />
            <p v-if="address(record)" class="immo-object__address"><v-icon size="small">mdi-map-marker-outline</v-icon> {{ address(record) }}</p>
        </template>
    </immo-entity-detail>
</template>

<script setup>
import { computed } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { formatDate } from '../composables/useImmoFormat.js'
import ImmoEntityDetail from '../components/immo-entity-detail.vue'
import ImmoXlinks from '../components/nav/immo-xlinks.vue'
import ImmoBuildingMeters from '../components/meters/immo-building-meters.vue'
import ImmoContracts from './contracts/immo.contracts.vue'
import ObjectMeters from '../components/object/object-meters.vue'
import ObjectSettlements from '../components/object/object-settlements.vue'
import ObjectTariff from '../components/object/object-tariff.vue'
import ObjectResult from '../components/object/object-result.vue'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()

// Feste Unterlisten (generisch) und Fachreiter je Ebene; Dokumente, Notizen und Fristen kommen aus den Anhängen der Entität
const LEVELS = {
    owner: { entity: 'owners_immo', tabs: [['ownerships_immo', 'holder_owner_id', 'ownerships'], ['processes_immo', 'owner_id', 'processes']], extra: ['contracts', 'tariff', 'result'] },
    plot: { entity: 'plots_immo', tabs: [['plot_buildings_immo', 'plot_id', 'buildings'], ['ownerships_immo', 'plot_id', 'ownerships'], ['cost_items_immo', 'plot_id', 'costs'], ['processes_immo', 'plot_id', 'processes']], extra: ['contracts', 'meters', 'tariff'] },
    building: { entity: 'buildings_immo', tabs: [['units_immo', 'building_id', 'units'], ['cost_items_immo', 'building_id', 'costs'], ['processes_immo', 'building_id', 'processes']], extra: ['contracts', 'meters', 'settlements', 'tariff', 'result'] },
    unit: { entity: 'units_immo', tabs: [['cost_items_immo', 'unit_id', 'costs'], ['work_orders_immo', 'unit_id', 'work_orders'], ['processes_immo', 'unit_id', 'processes']], extra: ['contracts', 'meters', 'tariff'] },
}
const level = computed(() => route.meta.immo_level)
const def = computed(() => LEVELS[level.value])
const scope = computed(() => ({ type: level.value, id: Number(route.params.id) }))
const featured = computed(() => def.value.tabs.map(([entity, column, key]) => ({ entity, column, title: t(`immo.object.tab.${key}`) })))
const TITLES = { contracts: 'immo.object.tab.contracts', meters: 'immo.object.tab.meters', settlements: 'immo.objtab.tab.settlements', tariff: 'immo.objtab.tab.tariff', result: 'immo.objtab.tab.result' }
const extra_tabs = computed(() => def.value.extra.map(key => ({ key, title: t(TITLES[key]) })))

function address(record) {
    const v = record.values
    return [v.street, [v.zipcode, v.city].filter(Boolean).join(' ')].filter(Boolean).join(', ')
}
</script>

<style scoped>
.immo-object__address { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
</style>
