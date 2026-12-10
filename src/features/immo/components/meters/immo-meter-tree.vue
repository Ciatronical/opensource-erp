<!-- src/features/immo/components/meters/immo-meter-tree.vue -->
<!--
    Zählerbaum eines Hauses als Bild: Hauptzähler, Unterzähler und die Rest-Messstelle mit Vorzeichen, letztem Stand,
    Verbrauch im Zeitraum, Warnsymbolen und aufklappbarem Rechenweg. Strukturänderungen (Zählerwechsel, Unterzähler,
    Messstelle anlegen) laufen über die Änderungsfunktionen bzw. die generischen Formulare.

    Props: building_id, period_from, period_to (JJJJ-MM-TT), compact
    Events: loaded(flat: [{ point, node }]) – für Stapel und Fälligkeiten
    expose: reload()
-->
<template>
    <div class="m-tree">
        <div class="m-tree__bar">
            <v-btn-toggle v-model="view" mandatory density="compact" variant="outlined" divided class="m-tree__view">
                <v-btn value="main" size="small">{{ t('immo.meters.tree.view_main') }}</v-btn>
                <v-btn value="stored" size="small">{{ t('immo.meters.tree.view_stored') }}</v-btn>
            </v-btn-toggle>
            <v-spacer />
            <v-menu v-if="store.can('meter.write')">
                <template #activator="{ props: act }"><v-btn class="meters-labelled" v-bind="act" size="small" variant="tonal" prepend-icon="mdi-plus">{{ t('immo.meters.tree.add_point') }}</v-btn></template>
                <v-list density="compact">
                    <v-list-item prepend-icon="mdi-home-outline" :title="t('immo.meters.tree.add_house')" @click="startCreate('building')" />
                    <v-list-item prepend-icon="mdi-door-closed" :title="t('immo.meters.tree.add_unit')" @click="startCreate('unit')" />
                </v-list>
            </v-menu>
            <v-btn size="small" variant="text" icon="mdi-refresh" :loading="loading" :aria-label="t('immo.refresh')" @click="load" />
        </div>

        <v-progress-linear v-if="loading && !tree" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <div v-else-if="tree && !tree.length" class="m-tree__empty">
            <v-icon size="x-large">mdi-counter</v-icon>
            <p>{{ t('immo.meters.tree.empty') }}</p>
            <p class="m-tree__hint">{{ t('immo.meters.tree.empty_hint') }}</p>
            <v-btn class="meters-labelled" v-if="store.can('meter.write')" color="primary" variant="flat" prepend-icon="mdi-plus" @click="startCreate('building')">{{ t('immo.meters.tree.add_point') }}</v-btn>
        </div>
        <div v-else-if="tree" class="m-tree__scroll">
            <p class="m-tree__period">{{ t('immo.meters.tree.period', { from: formatDate(period_from), to: formatDate(period_to) }) }}</p>
            <ul class="m-roots">
                <immo-meter-node
                    v-for="n in shown_tree"
                    :key="n.point.id + ':' + (n.as_rest ? 'r' : 'n')"
                    :node="n"
                    :findings="findings"
                    :units="units"
                    :names="names"
                    :to="period_to"
                    @read="read_point = $event"
                    @edit="edit_point = $event"
                    @swap="swap_point = $event"
                    @add_submeter="sub_point = $event"
                />
            </ul>
        </div>

        <immo-entity-dialog v-model="create_open" entity="meter_points_immo" :defaults="create_defaults" :title="t('immo.meters.tree.add_point')" :hide="create_hide" @saved="load" />
        <immo-entity-dialog v-model="edit_open" entity="meter_points_immo" :id="edit_point ? String(edit_point.id) : ''" @saved="load" />
        <immo-reading-dialog v-model="read_open" :point="read_point" :on="period_to" @saved="load" />
        <immo-structure-dialog v-model="swap_open" kind="swap" :point="swap_point" :building_id="building_id" :on="period_to" @saved="load" />
        <immo-structure-dialog v-model="sub_open" kind="submeter" :point="sub_point" :building_id="building_id" :on="period_to" @saved="load" />
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import ImmoEntityDialog from '../immo-entity-dialog.vue'
import ImmoMeterNode from './immo-meter-node.vue'
import ImmoReadingDialog from './immo-reading-dialog.vue'
import ImmoStructureDialog from './immo-structure-dialog.vue'
import { flattenTree, presentationTree } from './useMeters.js'

const props = defineProps({
    building_id: { type: [Number, String], required: true },
    period_from: { type: String, required: true },
    period_to: { type: String, required: true },
})
const emit = defineEmits(['loaded'])
const { t } = useI18n()
const store = immoStore()

const tree = ref(null)
const findings = ref({})
const units = ref({})
const loading = ref(false)
const error = ref(null)
const view = ref('main')
const create_defaults = ref({})
const create_hide = ref([])
const create_open = ref(false)
const edit_point = ref(null)
const read_point = ref(null)
const swap_point = ref(null)
const sub_point = ref(null)
const edit_open = computed({ get: () => !!edit_point.value, set: v => { if (!v) edit_point.value = null } })
const read_open = computed({ get: () => !!read_point.value, set: v => { if (!v) read_point.value = null } })
const swap_open = computed({ get: () => !!swap_point.value, set: v => { if (!v) swap_point.value = null } })
const sub_open = computed({ get: () => !!sub_point.value, set: v => { if (!v) sub_point.value = null } })

const shown_tree = computed(() => (view.value === 'main' ? presentationTree(tree.value) : tree.value))
const flat = computed(() => flattenTree(tree.value))
const names = computed(() => Object.fromEntries(flat.value.map(f => [f.node.point.id, f.node.point.name])))

/** Messstelle anlegen: gehört entweder zum Haus oder zu einer Einheit (genau eines von beidem) */
function startCreate(kind) {
    if (kind === 'building') {
        create_defaults.value = { building_id: Number(props.building_id), valid_from: props.period_from }
        create_hide.value = ['plot_id', 'unit_id', 'billing_group_id']
    } else {
        create_defaults.value = { valid_from: props.period_from }
        create_hide.value = ['plot_id', 'building_id', 'billing_group_id']
    }
    create_open.value = true
}

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('getMeterTree', { building_id: Number(props.building_id), on: props.period_from, to: props.period_to })
        tree.value = res.tree || []
        const ids = [...new Set(flattenTree(tree.value).map(f => f.node.point.id))]
        const unit_ids = [...new Set(flattenTree(tree.value).map(f => f.node.point.unit_id).filter(Boolean))]
        const [open, unit_rows] = await Promise.all([
            ids.length ? store.immoCall('entityList', { entity: 'compliance_findings_immo', limit: 500, columns: ['meter_point_id', 'severity_code', 'message', 'rule_code'],
                filter: [{ column: 'meter_point_id', op: 'in', value: ids }, { column: 'status_code', op: 'eq', value: 'open' }] }).catch(() => ({ rows: [] })) : { rows: [] },
            unit_ids.length ? store.immoCall('entityLookup', { entity: 'units_immo', ids: unit_ids, limit: 200 }).catch(() => ({ items: [] })) : { items: [] },
        ])
        const by = {}
        for (const r of open.rows || []) (by[r.values.meter_point_id] ||= []).push(r.values)
        findings.value = by
        units.value = Object.fromEntries((unit_rows.items || []).map(i => [i.key, i.label]))
        emit('loaded', flattenTree(tree.value).map(f => ({ point: f.node.point, node: f.node })))
    } catch (e) {
        error.value = e
        tree.value = null
    } finally {
        loading.value = false
    }
}
watch(() => [props.building_id, props.period_from, props.period_to], load, { immediate: true })
defineExpose({ reload: load })
</script>

<style scoped>
.m-tree__bar { display: flex; align-items: center; gap: var(--oserp-gap-sm); flex-wrap: wrap; margin-bottom: var(--oserp-gap); }
.m-tree__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
.m-tree__hint { max-width: 40rem; }
.m-tree__scroll { overflow-x: auto; padding-bottom: var(--oserp-gap); }
.m-tree__period { color: var(--oserp-text-muted); font-size: 0.85rem; margin-bottom: var(--oserp-gap); }
.m-roots { display: flex; justify-content: center; align-items: flex-start; list-style: none; margin: 0; padding: 0; min-width: min-content; }
.m-roots > :deep(.m-item) { padding-top: 0; }
.m-roots > :deep(.m-item)::before, .m-roots > :deep(.m-item)::after { display: none; }
@media (max-width: 760px) {
    .m-roots { flex-direction: column; align-items: stretch; }
    .m-roots > :deep(.m-item) { padding-left: 0; padding-top: var(--oserp-gap); }
}
</style>
