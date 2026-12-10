<!-- src/features/immo/components/immo-tree-node.vue -->
<!--
    Knoten des Objekt-Baums (Eigentümer → Grundstück → Haus → Einheit), Kinder werden beim
    Aufklappen geladen. Props: node { type, entity, id, label, sub }, depth
-->
<template>
    <li class="immo-node" role="treeitem" :aria-expanded="expandable ? open : undefined">
        <div class="immo-node__row" :style="{ paddingInlineStart: `calc(${depth} * var(--oserp-gap-xl))` }">
            <v-btn v-if="expandable" :icon="open ? 'mdi-chevron-down' : 'mdi-chevron-right'" size="x-small" variant="text" :loading="loading" :aria-label="t(open ? 'immo.tree.collapse' : 'immo.tree.expand')" @click="toggle" />
            <span v-else class="immo-node__spacer" />
            <v-icon size="small" class="immo-node__icon">{{ icon }}</v-icon>
            <router-link class="immo-node__label" :to="route">{{ node.label }}</router-link>
            <span v-if="node.sub" class="immo-node__sub">{{ node.sub }}</span>
        </div>
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <ul v-if="open" class="immo-node__children" role="group">
            <li v-if="loaded && !children.length" class="immo-node__none" :style="{ paddingInlineStart: `calc(${depth + 1} * var(--oserp-gap-xl))` }">{{ t('immo.tree.no_children') }}</li>
            <immo-tree-node v-for="c in children" :key="c.type + c.id" :node="c" :depth="depth + 1" />
        </ul>
    </li>
</template>

<script setup>
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../stores/immo.store.js'
import { immoEntityRoute } from '../composables/useImmoFormat.js'

const props = defineProps({ node: { type: Object, required: true }, depth: { type: Number, default: 0 } })
const { t } = useI18n()
const store = immoStore()

const open = ref(false)
const loading = ref(false)
const loaded = ref(false)
const error = ref(null)
const children = ref([])

const ICONS = { owner: 'mdi-account-tie-outline', plot: 'mdi-terrain', building: 'mdi-home-city-outline', unit: 'mdi-door-closed' }
const icon = computed(() => ICONS[props.node.type])
const expandable = computed(() => props.node.type !== 'unit' || props.node.has_children)
const route = computed(() => immoEntityRoute(props.node.entity, props.node.id))

const mkNode = (type, entity, id, label, sub = '') => ({ type, entity, id, label: label || '#' + id, sub })

async function fetchChildren() {
    const n = props.node
    const list = async (entity, column, id) => (await store.immoCall('entityList', { entity, filter: [{ column, op: 'eq', value: id }], limit: 200 })).rows || []
    if (n.type === 'owner') {
        const rows = await list('ownerships_immo', 'holder_owner_id', n.id)
        const seen = new Set()
        const out = []
        for (const r of rows) {
            const lab = Array.isArray(r.labels) ? {} : r.labels
            if (r.values.plot_id && !seen.has('p' + r.values.plot_id)) { seen.add('p' + r.values.plot_id); out.push(mkNode('plot', 'plots_immo', r.values.plot_id, lab.plot_id)) }
            else if (r.values.building_id && !r.values.plot_id && !seen.has('b' + r.values.building_id)) { seen.add('b' + r.values.building_id); out.push(mkNode('building', 'buildings_immo', r.values.building_id, lab.building_id)) }
        }
        return out
    }
    if (n.type === 'plot') {
        return (await list('plot_buildings_immo', 'plot_id', n.id)).map(r => mkNode('building', 'buildings_immo', r.values.building_id, (Array.isArray(r.labels) ? {} : r.labels).building_id))
    }
    if (n.type === 'building') {
        return (await list('units_immo', 'building_id', n.id)).filter(r => !r.values.parent_unit_id).map(r => ({ ...mkNode('unit', 'units_immo', r.key, r.label, r.values.floor_label || ''), has_children: false }))
    }
    return []
}
async function toggle() {
    open.value = !open.value
    if (open.value && !loaded.value) {
        loading.value = true
        error.value = null
        try { children.value = await fetchChildren(); loaded.value = true } catch (e) { error.value = e; open.value = false } finally { loading.value = false }
    }
}
</script>

<style scoped>
.immo-node { list-style: none; }
.immo-node__row { display: flex; align-items: center; gap: var(--oserp-gap-xs); min-height: 36px; }
.immo-node__spacer { display: inline-block; width: 28px; }
.immo-node__icon { color: var(--oserp-text-muted); }
.immo-node__label { color: inherit; text-decoration: none; font-weight: 500; }
.immo-node__label:hover { color: var(--oserp-primary); text-decoration: underline; }
.immo-node__sub { color: var(--oserp-text-muted); font-size: 0.875rem; }
.immo-node__children { padding: 0; margin: 0; }
.immo-node__none { color: var(--oserp-text-muted); font-size: 0.875rem; list-style: none; }
</style>
