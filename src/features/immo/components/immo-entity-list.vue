<!-- src/features/immo/components/immo-entity-list.vue -->
<!--
    Generische Liste einer Tabelle, serverseitig (entityList): Suche, Filter-Chips je Spalte
    nach Feldart, Sortierung, Seiten, Spaltenwahl, Stichtag bei Zeitraum-Tabellen, CSV-Export.

    Props:
      entity          Tabellenname
      parent_column   Verweisspalte einer Unterliste (fester Filter) + parent_id
      parent_id
      defaults        Vorbelegung beim Anlegen (Standard: { [parent_column]: parent_id })
      embedded        eingebettet (kompakt, ohne Kopf)
      title           Überschrift (leer = Name der Tabelle)
      navigate        Zeilenklick öffnet die Detailseite (Standard: ja, Kataloge öffnen das Formular)
    Events: open(row), changed
-->
<template>
    <div class="immo-list">
        <div class="immo-list__bar">
            <h2 v-if="!embedded" class="immo-list__title">{{ title_text }}</h2>
            <v-text-field
                v-if="show_tools"
                v-model="search"
                :label="t('immo.list.search')"
                prepend-inner-icon="mdi-magnify"
                clearable
                class="immo-list__search"
                @update:model-value="onSearch"
            />
            <v-spacer />
            <v-switch
                v-if="show_tools && meta?.has_validity"
                v-model="use_date"
                :label="t('immo.list.on_date')"
                color="primary"
                class="immo-list__switch"
                @update:model-value="reload"
            />
            <v-text-field v-if="show_tools && meta?.has_validity && use_date" v-model="on_date" type="date" class="immo-list__date" @update:model-value="reload" />
            <v-menu v-if="show_tools" :close-on-content-click="false">
                <template #activator="{ props: p }">
                    <v-btn v-bind="p" variant="tonal" prepend-icon="mdi-filter-plus-outline" size="small" :aria-label="t('immo.list.filter')">{{ t('immo.list.filter') }}</v-btn>
                </template>
                <v-card class="immo-list__filter-card">
                    <v-card-text>
                        <v-select v-model="draft.column" :items="filter_columns" item-title="title" item-value="name" :label="t('immo.list.column')" />
                        <v-select v-if="draft.column" v-model="draft.op" :items="op_items" item-title="title" item-value="value" :label="t('immo.list.operator')" />
                        <template v-if="draft_column && draft.op && !['is_null', 'not_null'].includes(draft.op)">
                            <immo-field
                                v-if="draft.op !== 'between' && draft.op !== 'in'"
                                :column="draft_field_column"
                                :entity="entity"
                                :model-value="draft.value"
                                @update:model-value="draft.value = $event"
                            />
                            <immo-field
                                v-else-if="draft.op === 'in'"
                                :column="{ ...draft_field_column, kind: 'list' }"
                                :entity="entity"
                                :model-value="draft.value"
                                @update:model-value="draft.value = $event"
                            />
                            <template v-else>
                                <immo-field :column="draft_field_column" :entity="entity" :model-value="draft.value" @update:model-value="draft.value = $event" />
                                <immo-field :column="draft_field_column" :entity="entity" :model-value="draft.value2" @update:model-value="draft.value2 = $event" />
                            </template>
                        </template>
                    </v-card-text>
                    <v-card-actions>
                        <v-spacer />
                        <v-btn color="primary" variant="flat" :disabled="!draft_ready" @click="addFilter">{{ t('immo.list.add_filter') }}</v-btn>
                    </v-card-actions>
                </v-card>
            </v-menu>
            <v-menu v-if="show_tools" :close-on-content-click="false">
                <template #activator="{ props: p }">
                    <v-btn v-bind="p" variant="text" icon="mdi-view-column-outline" size="small" :aria-label="t('immo.list.columns')" :title="t('immo.list.columns')" />
                </template>
                <v-list density="compact" class="immo-list__cols">
                    <v-list-item v-for="c in selectable_columns" :key="c.name" @click="toggleColumn(c.name)">
                        <template #prepend><v-checkbox-btn :model-value="shown.includes(c.name)" /></template>
                        <v-list-item-title>{{ colTitle(c) }}</v-list-item-title>
                    </v-list-item>
                </v-list>
            </v-menu>
            <v-btn v-if="show_tools" variant="text" icon="mdi-download" size="small" :loading="exporting" :aria-label="t('immo.list.export')" :title="t('immo.list.export')" @click="exportCsv" />
            <v-btn v-if="can_create && !no_create" color="primary" :variant="embedded ? 'tonal' : 'flat'" prepend-icon="mdi-plus" :aria-label="t('immo.new')" @click="openNew">{{ embedded ? t('immo.add') : t('immo.new') }}</v-btn>
        </div>

        <div v-if="filters.length" class="immo-list__chips">
            <v-chip v-for="(f, i) in filters" :key="i" closable size="small" @click:close="removeFilter(i)">{{ filterText(f) }}</v-chip>
            <v-btn variant="text" size="x-small" @click="clearFilters">{{ t('immo.list.clear_filters') }}</v-btn>
        </div>

        <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mb-2">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="reload">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>

        <v-data-table-server
            v-model:page="page"
            v-model:items-per-page="per_page"
            v-model:sort-by="sort_by"
            :headers="headers"
            :items="items"
            :items-length="total"
            :loading="loading"
            :mobile="display.smAndDown.value"
            :items-per-page-options="[10, 25, 50, 100]"
            density="compact"
            hover
            class="immo-list__table"
            @update:options="load"
            @click:row="(_e, { item }) => onRow(item._row)"
        >
            <template #item._actions="{ item }">
                <div class="immo-list__row-actions">
                    <v-btn v-if="row_can_update(item._row)" icon="mdi-pencil-outline" size="x-small" variant="text" :aria-label="t('immo.edit')" @click.stop="openEdit(item._row)" />
                    <v-btn v-if="row_can_delete(item._row)" icon="mdi-delete-outline" size="x-small" variant="text" :aria-label="t('immo.delete')" @click.stop="askDelete(item._row)" />
                </div>
            </template>
            <template #no-data>
                <div class="immo-list__empty">
                    <v-icon size="large">mdi-text-box-search-outline</v-icon>
                    <p>{{ filters.length || search ? t('immo.list.empty_filtered') : t('immo.list.empty') }}</p>
                    <v-btn v-if="can_create && !filters.length && !search" color="primary" variant="tonal" prepend-icon="mdi-plus" @click="openNew">{{ t('immo.list.empty_action') }}</v-btn>
                </div>
            </template>
        </v-data-table-server>

        <immo-entity-dialog v-model="dialog.open" :entity="entity" :id="dialog.id" :defaults="dialog_defaults" :hide="parent_column ? [parent_column] : []" @saved="onSaved" />
        <v-dialog v-model="confirm.open" max-width="420">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.delete_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="confirm.open = false" /></v-card-title>
                <v-card-text>
                    {{ t('immo.delete_text', { name: confirm.row?.label }) }}
                    <v-alert v-if="confirm.used_by" type="warning" variant="tonal" density="compact" class="mt-3">{{ t('immo.error.IMMO_IN_USE') }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="confirm.open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="error" variant="flat" :loading="confirm.busy" @click="doDelete">{{ t('immo.delete') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../stores/immo.store.js'
import { entityLabel, fieldLabel, formatValue, immoEntityRoute, catalogLabel } from '../composables/useImmoFormat.js'
import ImmoField from './immo-field.vue'
import ImmoEntityDialog from './immo-entity-dialog.vue'

const props = defineProps({
    entity: { type: String, required: true },
    parent_column: { type: String, default: '' },
    parent_id: { type: [String, Number], default: null },
    defaults: { type: Object, default: () => ({}) },
    embedded: Boolean,
    title: { type: String, default: '' },
    navigate: { type: Boolean, default: true },
    base_filter: { type: Array, default: () => [] },
    no_create: Boolean,
})
const emit = defineEmits(['open', 'changed'])
const { t } = useI18n()
const router = useRouter()
const route = useRoute()
const display = useDisplay()
const store = immoStore()

const meta = ref(null)
const access = ref({})
const rows = ref([])
const total = ref(0)
// Eingebettete kurze Listen bleiben ruhig: Suche, Filter, Spaltenwahl und Export erscheinen erst ab neun Zeilen
const show_tools = computed(() => !props.embedded || total.value > 8 || !!search.value || filters.value.length > 0)
const loading = ref(false)
const error = ref(null)
const search = ref('')
const page = ref(1)
const per_page = ref(props.embedded ? 10 : 25)
const sort_by = ref([])
const filters = ref([])
const use_date = ref(false)
const on_date = ref(new Date().toISOString().slice(0, 10))
const shown = ref([])
const exporting = ref(false)
const dialog = reactive({ open: false, id: null })
const confirm = reactive({ open: false, row: null, busy: false, used_by: false })
const draft = reactive({ column: null, op: null, value: null, value2: null })
let search_timer = null

const is_catalog = computed(() => !!meta.value?.catalog)
const title_text = computed(() => props.title || entityLabel(props.entity, store.entityInfo(props.entity)?.name || meta.value?.name))
const can_create = computed(() => access.value.create !== false && meta.value?.creatable !== false && !meta.value?.readonly)
const dialog_defaults = computed(() => ({ ...(props.parent_column ? { [props.parent_column]: Number(props.parent_id) } : {}), ...props.defaults }))

const all_columns = computed(() => meta.value?.columns || [])
const selectable_columns = computed(() => all_columns.value.filter(c => !c.hidden && !['json', 'longtext'].includes(c.kind) && c.name !== props.parent_column))
const filter_columns = computed(() => selectable_columns.value.map(c => ({ name: c.name, title: colTitle(c) })))
const colTitle = c => fieldLabel(props.entity, c.name, c.label)
const draft_column = computed(() => all_columns.value.find(c => c.name === draft.column))
const draft_field_column = computed(() => draft_column.value ? { ...draft_column.value, required: false, readonly: false } : null)

const OPS = {
    text: ['contains', 'eq', 'starts', 'ends', 'ne', 'is_null', 'not_null'],
    number: ['eq', 'gt', 'gte', 'lt', 'lte', 'between', 'is_null', 'not_null'],
    date: ['eq', 'gte', 'lte', 'between', 'is_null', 'not_null'],
    boolean: ['eq'],
    choice: ['eq', 'in', 'not_in', 'is_null', 'not_null'],
    reference: ['eq', 'is_null', 'not_null'],
}
const op_family = kind => ({
    integer: 'number', number: 'number', money: 'number', percent: 'number',
    date: 'date', datetime: 'date', time: 'date', boolean: 'boolean', choice: 'choice', reference: 'reference',
})[kind] || 'text'
const op_items = computed(() => (OPS[op_family(draft_column.value?.kind)] || OPS.text).map(value => ({ value, title: t(`immo.op.${value}`) })))
watch(() => draft.column, () => { draft.op = op_items.value[0]?.value || null; draft.value = null; draft.value2 = null })
const draft_ready = computed(() => {
    if (!draft.column || !draft.op) return false
    if (['is_null', 'not_null'].includes(draft.op)) return true
    if (draft.op === 'between') return draft.value != null && draft.value2 != null
    if (draft.op === 'in' || draft.op === 'not_in') return Array.isArray(draft.value) && draft.value.length > 0
    return draft.value !== null && draft.value !== undefined && draft.value !== ''
})

function addFilter() {
    const f = { column: draft.column, op: draft.op }
    if (draft.op === 'between') f.value = [draft.value, draft.value2]
    else if (!['is_null', 'not_null'].includes(draft.op)) f.value = draft.value
    filters.value = [...filters.value, f]
    draft.column = null
    reload()
}
function removeFilter(i) { filters.value = filters.value.filter((_, k) => k !== i); reload() }
function clearFilters() { filters.value = []; reload() }
function filterText(f) {
    const c = all_columns.value.find(x => x.name === f.column)
    const col = c ? colTitle(c) : f.column
    const show = v => c ? formatValue(c, v, {}) || String(v) : String(v)
    const val = Array.isArray(f.value) ? f.value.map(show).join(' – ') : (f.value === undefined ? '' : show(f.value))
    return `${col} ${t(`immo.op.${f.op}`)} ${val}`.trim()
}

const display_columns = computed(() => {
    const byName = Object.fromEntries(all_columns.value.map(c => [c.name, c]))
    // Spalten, die in allen sichtbaren Zeilen leer sind, blenden sich aus (nur wenn die Liste vollständig geladen ist); die erste bleibt immer
    const complete = rows.value.length > 0 && total.value <= rows.value.length
    const empty = n => complete && rows.value.every(r => { const v = r.values?.[n]; return v === null || v === undefined || v === '' || (Array.isArray(v) && !v.length) })
    return shown.value.map(n => byName[n]).filter(Boolean).filter((c, i) => i === 0 || !empty(c.name))
})
const headers = computed(() => [
    ...display_columns.value.map(c => ({ title: colTitle(c), key: c.name, sortable: true })),
    { title: '', key: '_actions', sortable: false, align: 'end', width: 90 },
])
const items = computed(() => rows.value.map(r => {
    const it = { _row: r }
    for (const c of display_columns.value) {
        it[c.name] = c.kind === 'choice' && c.ref?.entity
            ? catalogLabel(c.ref.entity, r.values?.[c.name], r.labels?.[c.name])
            : formatValue(c, r.values?.[c.name], r.labels || {}, props.entity)
    }
    return it
}))

const row_can_update = r => access.value.update !== false && !meta.value?.readonly && !(r.values?.is_system)
const row_can_delete = r => access.value.delete !== false && !meta.value?.readonly && !(r.values?.is_system)

function storageKey() { return `immo.cols.${props.entity}` }
function initColumns() {
    let saved = null
    try { saved = JSON.parse(localStorage.getItem(storageKey()) || 'null') } catch { /* ignorieren */ }
    const valid = new Set(selectable_columns.value.map(c => c.name))
    const base = (saved || meta.value.list_columns || []).filter(n => valid.has(n))
    shown.value = base.length ? base : selectable_columns.value.slice(0, 6).map(c => c.name)
}
function toggleColumn(name) {
    shown.value = shown.value.includes(name) ? shown.value.filter(n => n !== name) : [...shown.value, name]
    try { localStorage.setItem(storageKey(), JSON.stringify(shown.value)) } catch { /* ignorieren */ }
    load()
}

function buildPayload(limit, offset) {
    const f = [...props.base_filter, ...filters.value]
    if (props.parent_column) f.unshift({ column: props.parent_column, op: 'eq', value: Number(props.parent_id) })
    const p = { entity: props.entity, filter: f, limit, offset, columns: shown.value }
    if (is_catalog.value && !p.columns.includes('is_system') && all_columns.value.some(c => c.name === 'is_system')) p.columns = [...p.columns, 'is_system']
    if (search.value) p.search = search.value
    if (sort_by.value.length) p.sort = sort_by.value.map(s => ({ column: s.key, dir: s.order === 'desc' ? 'desc' : 'asc' }))
    if (meta.value?.has_validity && use_date.value && on_date.value) p.on_date = on_date.value
    return p
}

async function load() {
    if (!meta.value) return
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('entityList', buildPayload(per_page.value, (page.value - 1) * per_page.value))
        rows.value = (res.rows || []).map(r => ({ ...r, labels: Array.isArray(r.labels) ? {} : (r.labels || {}), values: Array.isArray(r.values) ? {} : (r.values || {}) }))
        total.value = res.total || 0
    } catch (e) {
        error.value = e
        rows.value = []
    } finally {
        loading.value = false
    }
}
function reload() { page.value = 1; load() }
function onSearch() {
    clearTimeout(search_timer)
    search_timer = setTimeout(reload, 300)
}

async function init() {
    error.value = null
    try {
        const m = await store.metaEntity(props.entity)
        meta.value = m.meta
        access.value = m.access || {}
        filters.value = []
        search.value = ''
        page.value = 1
        initColumns()
        await load()
        // ?new=1 (Schnellzugriff): gleich das Formular zum Anlegen öffnen
        if (route.query.new === '1' && can_create.value) {
            openNew()
            router.replace({ query: { ...route.query, new: undefined } })
        }
    } catch (e) {
        error.value = e
    }
}
watch(() => [props.entity, props.parent_id], init, { immediate: true })

function keyText(row) { return typeof row.key === 'object' ? JSON.stringify(row.key) : row.key }
function onRow(row) {
    emit('open', row)
    if (!props.navigate) return
    if (is_catalog.value) { if (row_can_update(row)) openEdit(row); return }
    if (typeof row.key === 'object') return
    router.push(immoEntityRoute(props.entity, row.key))
}
function openNew() { dialog.id = null; dialog.open = true }
function openEdit(row) { dialog.id = keyText(row); dialog.open = true }
function onSaved() { load(); emit('changed') }
function askDelete(row) { confirm.row = row; confirm.used_by = false; confirm.open = true }
async function doDelete() {
    confirm.busy = true
    try {
        await store.immoCall('entityDelete', { entity: props.entity, id: keyText(confirm.row) })
        toast.success(t('immo.deleted'))
        confirm.open = false
        load()
        emit('changed')
    } catch (e) {
        confirm.used_by = e.code === 'IMMO_IN_USE'
        store.showError(e)
    } finally {
        confirm.busy = false
    }
}

/** CSV-Export mit den gewählten Spalten und Filtern (bis 10 000 Zeilen, Semikolon, UTF-8 mit BOM) */
async function exportCsv() {
    exporting.value = true
    try {
        const out = []
        const head = display_columns.value.map(colTitle)
        out.push(head)
        for (let offset = 0; offset < 10000; offset += 500) {
            const res = await store.immoCall('entityList', buildPayload(500, offset))
            for (const r of res.rows || []) {
                const labels = Array.isArray(r.labels) ? {} : (r.labels || {})
                out.push(display_columns.value.map(c => formatValue(c, r.values?.[c.name], labels, props.entity)))
            }
            if (!res.rows || res.rows.length < 500) break
        }
        const esc = v => `"${String(v ?? '').replace(/"/g, '""')}"`
        const blob = new Blob(['﻿' + out.map(r => r.map(esc).join(';')).join('\r\n')], { type: 'text/csv;charset=utf-8' })
        const url = URL.createObjectURL(blob)
        const a = document.createElement('a')
        a.href = url
        a.download = `${props.entity}.csv`
        a.click()
        URL.revokeObjectURL(url)
    } catch (e) {
        store.showError(e)
    } finally {
        exporting.value = false
    }
}

defineExpose({ reload })
</script>

<style scoped>
.immo-list__bar { display: flex; align-items: center; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap-sm); }
.immo-list__title { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); }
.immo-list__search { min-width: 200px; max-width: 320px; flex: 1 1 200px; }
.immo-list__date { max-width: 170px; }
.immo-list__switch { flex: 0 0 auto; }
.immo-list__filter-card { min-width: 300px; max-width: 360px; }
.immo-list__chips { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap-sm); }
.immo-list__cols { max-height: 360px; overflow: auto; }
.immo-list__table :deep(tbody tr) { cursor: pointer; }
.immo-list__row-actions { display: flex; justify-content: flex-end; }
.immo-list__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
</style>
